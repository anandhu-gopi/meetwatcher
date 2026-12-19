import MeetCore
import SwiftUI

/// What the mic hears. Deliberately not observable: it changes many times a second and only timed drawing reads it.
final class Pulse {
    var hit = 0.0
    var near = true
    var heard = Date.distantPast       // the last time someone spoke
    private(set) var voices = 1        // the dots split into this many groups
    private(set) var isCounted = false // the final labels are in, and can differ from what was guessed live
    private(set) var speaking: SpeakerID?    // nil = not known soon enough, so all groups move together
    private var meter = VoiceMeter()

    func start() { meter = VoiceMeter(); heard = .distantPast; hit = 0; voices = 1; isCounted = false; speaking = nil }

    func hear(voice: SpeakerID, late: TimeInterval) {
        voices = min(Field.most, max(voices, voice + 1))
        speaking = late < 2.5 && voice < voices ? voice : nil
    }

    func count(_ people: Int) {
        voices = min(Field.most, people)
        isCounted = true
        speaking = nil
    }

    func hear(_ level: Float) {
        let voice = meter.hear(level, at: Date.now.timeIntervalSinceReferenceDate)
        guard voice > 0 else { return }
        hit = 0.45 + 0.55 * voice
        near = meter.isNear
        heard = .now
    }
}

/// One set of 271 dots that takes a different shape for each thing the app is doing.
/// They part around a finger, spring back, and ripple when touched.
struct DotField: View {
    /// `making`: the notes model is at work. Without a step it has not said what it is doing.
    enum Mode: Equatable { case idle, live, voices, writing, checking, making(WritingStep?), stopped }

    let mode: Mode
    let pulse: Pulse
    let field: Field
    @GestureState private var finger: CGPoint?      // resets itself even when the system interrupts the touch
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: still)) { timeline in
            Canvas { g, size in
                guard !field.isFlying else { return }       // they are on their way to the text, see `DotsBecomeText`
                field.fit(size)
                field.advance(mode, pulse, to: timeline.date, still: still)
                g.translateBy(x: field.origin.x, y: field.origin.y)
                g.scaleBy(x: field.scale, y: field.scale)
                g.draw(dots: field.dots.lazy.map { d in (CGPoint(x: d.x + d.shift.dx, y: d.y + d.shift.dy), max(mode.smallest, d.r + d.swell)) })
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { field.frame = $0 }
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0).updating($finger) { value, finger, _ in finger = value.location }, isEnabled: !still)
        .onChange(of: finger) { _, now in field.touch(now) }
        // No buzz while recording: the mic would hear it.
        .sensoryFeedback(.impact(flexibility: .soft), trigger: finger != nil) { _, down in down && mode != .live }
        .accessibilityHidden(true)
    }
}

private extension DotField.Mode {
    var smallest: Double { if case .making = self { 0 } else { 0.4 } }
}

private extension GraphicsContext {
    /// A few shades, each drawn in one go: the notes model needs the processor at the same time.
    func draw(dots: some Sequence<(at: CGPoint, r: Double)>) {
        var shades = [Path](repeating: Path(), count: 9)
        for (p, r) in dots where r > 0.15 {
            shades[Int(min(1, r / 3) * 8)].addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        }
        for (i, path) in shades.enumerated() where !path.isEmpty { fill(path, with: .color(.dots.opacity(0.35 + 0.65 * Double(i) / 8))) }
    }
}

/// One set of dots for the whole app, so they never start over when the screen changes.
final class Field {
    struct Dot {
        var home = CGPoint.zero, ring = 0.0           // sphere
        var group = 0, seat = CGPoint.zero, depth = 0.0     // one group per voice; depth 0 = its middle, 1 = its edge
        var text = CGPoint.zero                       // rows like a page of writing
        var slot: Int?                                // its place in the rows of what was said
        var vx = 0.0, vy = 0.0
        var x = 0.0, y = 0.0, r = 1.0
        var shift = CGVector.zero, speed = CGVector.zero, swell = 0.0   // added by touch, on top of the shape
    }
    struct Ripple { let center: CGPoint; var age = 0.0 }
    static let size = CGSize(width: 390, height: 330)
    private static let center = CGPoint(x: 195, y: 165), gap = 14.6

    var dots: [Dot] = []
    private var hit = 0.0, level = 0.0, near = 1.0
    private var hubs = [center], reach = 131.4, loose = 0.0
    private var share = [1.0]                         // how much each group moves with the sound
    var scale = 1.0, origin = CGPoint.zero            // where the field was last drawn, to place the finger in it
    private var finger: CGPoint?
    private var ripples: [Ripple] = []
    private var drawn: Date?, mode = DotField.Mode.idle, since = 0.0, drifted = 0.0
    var frame = CGRect.zero                           // on the whole screen
    private(set) var flight: [Flight] = []

    private var top = 0.0, bottom = size.height       // the drawing area can be taller than the shapes, which stay in its middle

    /// When the area changes, the dots stay where they are on the screen and move from there.
    func fit(_ area: CGSize) {
        let scale = min(area.width / Self.size.width, area.height / Self.size.height)
        let origin = CGPoint(x: (area.width - Self.size.width * scale) / 2, y: (area.height - Self.size.height * scale) / 2)
        guard scale > 0, scale != self.scale || origin != self.origin else { return }
        if drawn != nil {
            for i in dots.indices { (dots[i].x, dots[i].y) = ((self.origin.x + dots[i].x * self.scale - origin.x) / scale, (self.origin.y + dots[i].y * self.scale - origin.y) / scale) }
        }
        (self.scale, self.origin) = (scale, origin)
        (top, bottom) = (-origin.y / scale, (area.height - origin.y) / scale)
        slots = []
    }

    init() {
        for k in 0...9 {
            let n = k == 0 ? 1 : 6 * k
            for j in 0..<n {
                let a = Double(j) / Double(n) * 2 * .pi + Double(k) * 0.5, d = Double(k) * Self.gap
                let p = CGPoint(x: Self.center.x + cos(a) * d, y: Self.center.y + sin(a) * d)
                dots.append(Dot(home: p, ring: Double(k) / 9, x: p.x, y: p.y))
            }
        }
        dots.sort { ($0.home.y, $0.home.x) < ($1.home.y, $1.home.x) }

        split(into: 1)
        var slots: [CGPoint] = []
        for (row, n) in [28, 24, 27, 15, 0, 26, 28, 21, 0, 27, 25, 28, 22].enumerated() {
            for c in 0..<n { slots.append(CGPoint(x: 38 + Double(c) * 11.6, y: 30 + Double(row) * 22)) }
        }
        for i in dots.indices {
            dots[i].text = slots[min(i, slots.count - 1)]
        }
    }

    /// Where the groups sit and how far each reaches, for 2, 3, 4 … voices. A voice stays in its corner as others join.
    private static let places: [(reach: Double, hubs: [(x: Double, y: Double)])] = [
        (84, [(104, 165), (286, 165)]),
        (66, [(104, 96), (286, 96), (195, 246)]),
        (66, [(108, 88), (282, 88), (108, 242), (282, 242)]),
        (54, [(72, 92), (318, 92), (132, 240), (258, 240), (195, 92)]),
        (54, [(72, 92), (318, 92), (72, 238), (318, 238), (195, 92), (195, 238)]),
        (50, [(120, 60), (270, 60), (120, 270), (270, 270), (66, 165), (324, 165), (195, 165)]),
        (50, [(66, 60), (324, 60), (66, 270), (324, 270), (195, 60), (195, 270), (132, 165), (258, 165)]),
    ]
    static let most = places.count + 1

    private func split(into n: Int) {
        loose = share.count == n ? 0 : 1
        share = (0..<n).map { $0 < share.count ? share[$0] : 0 }
        guard n > 1 else {
            (hubs, reach) = ([Self.center], 9 * Self.gap)
            for i in dots.indices { dots[i].group = 0; dots[i].seat = dots[i].home; dots[i].depth = dots[i].ring }
            return
        }
        let place = Self.places[n - 2]
        hubs = place.hubs.map { CGPoint(x: $0.x, y: $0.y) }
        reach = place.reach
        // Every group takes the dots closest to it, so the shape pulls apart instead of being shuffled.
        let pairs = dots.indices.flatMap { i in (0..<n).map { (dot: i, group: $0, far: hypot(dots[i].x - hubs[$0].x, dots[i].y - hubs[$0].y)) } }
        var taken = Set<Int>(), used = [Int](repeating: 0, count: n)
        for (i, h, _) in pairs.sorted(by: { $0.far < $1.far }) {
            let room = dots.count / n + (h < dots.count % n ? 1 : 0)
            guard used[h] < room, taken.insert(i).inserted else { continue }
            let k = Double(used[h]) + 0.5, depth = sqrt(k / Double(room))
            used[h] += 1
            dots[i].group = h
            dots[i].depth = depth
            dots[i].seat = CGPoint(x: hubs[h].x + reach * depth * cos(k * 2.39996), y: hubs[h].y + reach * depth * sin(k * 2.39996))
        }
    }

    /// The same speed however many frames the phone manages while a model is running.
    func advance(_ mode: DotField.Mode, _ pulse: Pulse, to now: Date, still: Bool) {
        let t = still ? 1.3 : now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
        let ticks = still ? 1 : min(4, max(1, Int(((drawn.map { now.timeIntervalSince($0) } ?? 0) * 60).rounded())))
        drawn = now
        if mode != self.mode {
            if case .making = mode, case .making = self.mode {} else { drifted = -90 }
            self.mode = mode
            since = t
            for i in dots.indices { dots[i].vx = 0; dots[i].vy = 0 }
        }
        for k in 1...ticks {
            if case .making(let step) = mode { make(step, at: t - Double(ticks - k) / 60, still: still) } else { self.step(mode, pulse, at: t - Double(ticks - k) / 60, still: still) }
            if !still { feel() }
        }
    }

    private func step(_ mode: DotField.Mode, _ pulse: Pulse, at t: Double, still: Bool) {
        let live = mode == .live
        hit = max(hit, pulse.hit) * 0.965
        pulse.hit = 0
        level += ((live ? hit : 0) - level) * (still ? 1 : 0.2)
        near += ((pulse.near ? 1 : 0) - near) * (still ? 1 : 0.1)
        // Before anyone is counted, three stands for "sorting them".
        let groups = live || (mode == .voices && (pulse.isCounted || pulse.voices > 1)) ? pulse.voices : mode == .voices ? 3 : share.count
        if groups != share.count { split(into: groups) }
        for g in share.indices {
            let to = pulse.speaking.map { $0 == g ? 1 : 0 } ?? (groups == 1 ? 1 : 0.6)
            share[g] += (to - share[g]) * (still ? 1 : 0.12)
        }
        loose *= 0.97
        let move = still ? 1 : 0.11 - 0.065 * loose, grow = still ? 1 : 0.22      // slow enough to see it pull apart
        let scan = still ? 130 : (t * 190).truncatingRemainder(dividingBy: 380) - 20

        for i in dots.indices {
            let d = dots[i]
            var to = d.home, r: Double
            switch mode {
            case .idle: r = 1.1 + 4.6 * (1 - d.ring) * (0.84 + 0.16 * sin(t * 1.4 - d.ring * 5))
            case .live:
                let hub = hubs[d.group], level = level * share[d.group], core = 1 - d.depth, size = reach / (9 * Self.gap)
                let close = groups > 1 ? 1 : near          // with groups, the place already says who it is
                let wave = 0.5 + 0.5 * sin(d.depth * (3 + 8 * size) - t * 7)
                let loud = close * 5.6 * pow(core, 0.7) + (1 - close) * 3.8 * d.depth * d.depth
                // Even in silence a slow wave keeps going outwards: it is listening.
                let calm = 0.5 + 0.5 * sin(d.depth * 6 - t * 2.4 - Double(d.group))
                let rest = (1.4 * core + 1.5 * calm * (0.25 + 0.75 * core)) * (0.4 + 0.6 * share[d.group])    // the others step back
                r = 1.2 + (1 - level) * rest + level * loud * (0.4 + 0.6 * wave)
                let push = level * (groups > 1 ? 10 : 7) * wave / reach
                to = CGPoint(x: d.seat.x + (d.seat.x - hub.x) * push, y: d.seat.y + (d.seat.y - hub.y) * push)
            case .voices:
                to = d.seat
                r = 3 - 1.45 * d.depth * d.depth + 0.35 * sin(t * 2 + d.depth * d.depth * 36)
            case .writing: to = d.text; r = 3.1
            case .checking: to = d.text; r = 2.1 + 2.6 * exp(-pow((d.text.y - scan) / 26, 2))
            case .stopped: to = d.text; r = d.text.y > 130 ? 1.1 : 3.1
            case .making: r = d.r
            }
            dots[i].x += (to.x - d.x) * move
            dots[i].y += (to.y - d.y) * move
            dots[i].r += (r - d.r) * grow
        }
    }

    // MARK: Making the notes

    /// The meeting itself as rows: a block of dots for each thing someone said, as long as its words, on that person’s side.
    /// A short meeting gets big blocks that fill the screen. A long one drifts past.
    private struct Slot { let x: Double; var y: Double }
    var said: [(words: Int, who: Int)] = [] { didSet { slots = [] } }
    private var slots: [Slot] = [], loop = 0.0, first = 0, size = 1.0     // `loop`: how far it drifts before it starts over, 0 = it all fits

    private func layRows() {
        let said = said.isEmpty ? [(6, 0), (9, 1), (4, 0), (8, 1), (7, 0)] : said
        let people = Set(said.map(\.who)).sorted(), widest = people.count == 1 ? 29 : 18, gap = 11.2
        let words = Double(said.reduce(0) { $0 + $1.words }), drifts = words * 1.3 > Double(dots.count)
        let each = drifts ? 1.3 : Double(dots.count) / max(1, words)
        var y = 0.0
        for (words, who) in said {
            var left = max(3, Int(Double(words) * each))
            let side = people.count == 1 ? 0 : Double(people.firstIndex(of: who)!) / Double(people.count - 1)
            let x = 30 + (330 - Double(min(left, widest) - 1) * gap) * side
            while left > 0 {
                for c in 0..<min(left, widest) { slots.append(Slot(x: x + Double(c) * gap, y: y)) }
                left -= widest
                y += 1
            }
            y += 0.75
        }
        let room = bottom - top - 44
        let pitch = drifts ? 23 * max(1, 1.2 * room / (y * 23 * Double(dots.count) / Double(slots.count))) : min(44, room / max(1, y - 1.75))
        let start = drifts ? top + 22 : top + 22 + (room - pitch * (y - 1.75)) / 2
        for i in slots.indices { slots[i].y = start + slots[i].y * pitch }
        (loop, first, size) = (drifts ? y * pitch : 0, 0, min(1.3, pitch / 23))
        for i in dots.indices { dots[i].slot = nil }
    }

    /// A soft glow moves through the rows for as long as it takes: down while reading, across for to-dos, up for decisions.
    private func make(_ step: WritingStep?, at t: Double, still: Bool) {
        if slots.isEmpty { layRows() }
        let age = max(0, t - since), drift = loop == 0 || still ? 0 : max(0, drifted)
        if loop > 0, !still { drifted += 0.28 }
        func y(_ n: Int) -> Double { slots[n % slots.count].y + Double(n / slots.count) * loop - drift }
        while loop > 0, y(first) < top - 20 { first += 1 }
        let scan = (age * 0.42).truncatingRemainder(dividingBy: 1.5) - 0.25

        for i in dots.indices {
            let d = dots[i], n = first + ((i - first) % dots.count + dots.count) % dots.count
            guard loop > 0 || n < slots.count else { dots[i].r *= still ? 0 : 0.85; continue }
            let slot = CGPoint(x: slots[n % slots.count].x, y: y(n))
            let across = slot.x / Self.size.width, down = (slot.y - top) / (bottom - top)
            let place = switch step { case .reading, nil: down * 0.88 + across * 0.12; case .todos: across * 0.8 + down * 0.2; case .decisions: 1 - down * 0.88 - across * 0.12; case .summary: (across + down) / 2 }
            let edge = min(1, max(0, min(slot.y - top, bottom - slot.y) / 26))
            let r = edge * size * (still ? 3 : 2.6 + 0.3 * sin(t * 1.5 + Double(i) * 0.4) + 2.3 * exp(-pow((place - scan) / 0.13, 2)))
            if still || (d.slot != nil && d.slot != n) {          // left at the top, enters at the bottom
                dots[i].slot = n
                (dots[i].x, dots[i].y, dots[i].r, dots[i].vx, dots[i].vy) = (slot.x, slot.y, still ? r : 0, 0, 0)
                continue
            }
            dots[i].slot = n
            let to = CGPoint(x: slot.x + 2.2 * sin(t * 0.9 + slot.y / 60), y: slot.y + 2.6 * sin(t * 1.1 + slot.x / 70))
            let stiff = 0.008 + 0.03 * min(1, max(0, age * 1.6 - Double(i % 23) / 23))       // they set off one by one
            dots[i].vx = (d.vx + (to.x - d.x) * stiff) * 0.77
            dots[i].vy = (d.vy + (to.y - d.y) * stiff) * 0.77
            dots[i].x += dots[i].vx
            dots[i].y += dots[i].vy
            dots[i].r += (r - d.r) * 0.16
        }
    }

    // MARK: Becoming text

    struct Flight { let from: CGPoint, r: Double; var to: CGPoint?, due = 0.0 }
    var isFlying: Bool { !flight.isEmpty }

    func takeOff() {
        flight = dots.map { d in
            Flight(from: CGPoint(x: frame.minX + origin.x + (d.x + d.shift.dx) * scale, y: frame.minY + origin.y + (d.y + d.shift.dy) * scale), r: max(0, d.r + d.swell) * scale)
        }.sorted { ($0.from.y / 16).rounded() == ($1.from.y / 16).rounded() ? $0.from.x < $1.from.x : $0.from.y < $1.from.y }
    }

    /// Spreads the dots over the lines of the finished text.
    func land(on lines: [CGRect]) {
        let long = lines.reduce(0) { $0 + $1.width }
        guard isFlying, flight[0].to == nil, long > 0 else { return }
        let gap = max(5, long / Double(flight.count))
        var i = 0
        for (n, line) in lines.enumerated() {
            var x = gap / 2
            while x < line.width, i < flight.count {
                flight[i].to = CGPoint(x: line.minX + x, y: line.midY)
                flight[i].due = Writing.due(line: n, of: lines.count, x: x)
                x += gap; i += 1
            }
        }
    }

    /// The next time the dots are needed they start from where they always start.
    func arrived() {
        flight = []
        for i in dots.indices { (dots[i].x, dots[i].y, dots[i].r, dots[i].swell, dots[i].shift) = (dots[i].home.x, dots[i].home.y, 0.5, 0, .zero) }
        split(into: 1)
    }

    // MARK: Touch

    func touch(_ p: CGPoint?) {
        guard let p else { return finger = nil }
        let at = CGPoint(x: (p.x - origin.x) / scale, y: (p.y - origin.y) / scale)
        if finger == nil { ripples = ripples.suffix(5) + [Ripple(center: at)] }
        finger = at
    }

    private func feel() {
        for i in ripples.indices { ripples[i].age += 1 / 60 }
        ripples.removeAll { $0.age > 1.2 }
        for i in dots.indices {
            let d = dots[i]
            var to = CGVector.zero, swell = 0.0
            func push(from c: CGPoint, by strength: (Double) -> Double, swelling: Double) {
                let dx = d.x - c.x, dy = d.y - c.y, far = max(1, hypot(dx, dy)), s = strength(far)
                to.dx += dx / far * s
                to.dy += dy / far * s
                swell += s * swelling
            }
            if let finger { push(from: finger, by: { 52 * pow(max(0, 1 - $0 / 120), 1.5) }, swelling: 0.07) }
            for ripple in ripples {
                push(from: ripple.center, by: { 20 * (1 - ripple.age / 1.2) * exp(-pow(($0 - ripple.age * 300) / 26, 2)) }, swelling: 0.16)
            }
            // Keeps pushed dots inside the drawing area.
            to.dx = min(max(to.dx, min(0, 6 - d.x)), max(0, Self.size.width - 6 - d.x))
            to.dy = min(max(to.dy, min(0, top + 6 - d.y)), max(0, bottom - 6 - d.y))
            dots[i].speed.dx = (d.speed.dx + (to.dx - d.shift.dx) * 0.09) * 0.8
            dots[i].speed.dy = (d.speed.dy + (to.dy - d.shift.dy) * 0.09) * 0.8
            dots[i].shift.dx += dots[i].speed.dx
            dots[i].shift.dy += dots[i].speed.dy
            dots[i].swell += (swell - d.swell) * 0.25
        }
    }
}

/// When each letter of a finished text appears, in seconds. The dots and the letters follow the same clock.
enum Writing {
    static let time = 2.4
    static func due(line: Int, of lines: Int, x: Double) -> Double { 0.5 + Double(line) * min(0.11, 0.8 / Double(max(1, lines))) + 0.42 * x / 340 }
}

/// Flies the dots from where they were to the lines of the summary, where they turn into letters.
struct DotsBecomeText: View {
    let field: Field
    let start: Date

    var body: some View {
        GeometryReader { place in
            let corner = place.frame(in: .global).origin
            TimelineView(.animation) { timeline in
                Canvas { g, _ in
                    let t = timeline.date.timeIntervalSince(start)
                    g.translateBy(x: -corner.x, y: -corner.y)
                    g.draw(dots: field.flight.enumerated().lazy.map { i, d in
                        guard let to = d.to else { return (CGPoint(x: d.from.x, y: d.from.y), d.r * max(0, 1 - t / 0.45)) }
                        let way = min(1, max(0, (t - 0.12 * Double(i % 5) / 5) / 0.62)), eased = way * way * (3 - 2 * way)
                        let bend = sin(.pi * eased) * (Double(i % 7) - 3) * 7
                        let at = CGPoint(x: d.from.x + (to.x - d.from.x) * eased + bend, y: d.from.y + (to.y - d.from.y) * eased)
                        return (at, (d.r + (2.1 - d.r) * eased) * min(1, max(0, 1 - (t - d.due) / 0.24)))
                    })
                }
            }
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Draws a text letter by letter, where the dots have just landed.
@available(iOS 18, *)
struct Letters: TextRenderer {
    var time: Double
    var animatableData: Double { get { time } set { time = newValue } }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        for (n, line) in layout.enumerated() {
            let left = line.typographicBounds.rect.minX
            for run in line {
                for letter in run {
                    let shown = min(1, max(0, (time - Writing.due(line: n, of: layout.count, x: letter.typographicBounds.rect.midX - left)) / 0.2))
                    guard shown > 0 else { continue }
                    var g = ctx
                    g.opacity = shown
                    g.translateBy(x: 0, y: 3 * (1 - shown))
                    g.draw(letter)
                }
            }
        }
    }
}
