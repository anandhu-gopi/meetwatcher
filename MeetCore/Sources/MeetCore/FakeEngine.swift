import Foundation

/// Replays the scripted bench meeting so the screens can be built and demoed without any model.
/// Rough live text uses mistakes the small speech models really made in the bench.
public actor FakeEngine: MeetingEngine {
    struct Said { let start: TimeInterval; let end: TimeInterval; let speaker: Int; let rough: String; let text: String; let display: String; let doubtful: [String] }
    struct Draft {
        let id = UUID()
        var kind: NoteItem.Kind; var about: String; var text: String; var line: Int; var quote: String
        var said: String? = nil     // the speaker's own sentence, shown until the short title is ready; nil = the quote
        var owner: Owner = .open; var due: (spoken: String, when: Due)? = nil
        var changedFrom: String? = nil; var check = false
        var replacedLater = false   // written by the model, then beaten by a later item in the checks
    }
    enum Due { case coming(weekday: Int), followingWeek(weekday: Int) }
    struct Missing: Error {}

    private var meetings: [MeetingID: Meeting] = [:]
    private var listeners: [MeetingID: [UUID: AsyncStream<MeetingEvent>.Continuation]] = [:]
    private var lineIDs: [MeetingID: [UUID]] = [:]
    private var people: [MeetingID: Int] = [:]
    private var recording: MeetingID?
    private var stuck: [MeetingID: String] = [:]   // why the notes stopped, told again when the meeting is reopened
    private var work: Task<Void, Never>?
    private var corrections: [Task<Void, Never>] = []
    private let speed: Double, loading: TimeInterval, thinking: TimeInterval
    private var failures: Int
    private let script: [Said]
    private let folder = Bundle.module.resourceURL!.appending(path: "Sample")

    /// `failures`: how many times writing the notes fails before it works, to show the retry screen.
    /// `loading`: seconds the models take to load, to show the first launch on a new phone.
    /// `thinking`: seconds a notes model works after the transcript is ready. 0 = the phone has no such model.
    public init(speed: Double = 1, failures: Int = 0, loading: TimeInterval = 0, thinking: TimeInterval = 0) {
        self.thinking = thinking
        self.speed = speed
        self.loading = loading
        self.failures = failures
        script = Self.load(folder.appending(path: "meeting.json"))
    }

    public func warmUp() async throws { try await Task.sleep(for: .seconds(loading)) }

    // MARK: Recording

    public func start(title: String, names: [String]) async throws -> MeetingID {
        let id = MeetingID()
        meetings[id] = Meeting(id: id, title: title, startedAt: .now)
        lineIDs[id] = script.map { _ in UUID() }
        people[id] = 3
        recording = id
        work = Task { await live(id) }
        return id
    }

    private func live(_ id: MeetingID) async {
        var now: TimeInterval = 0, voices: [Int] = []
        for (i, said) in script.enumerated() {
            guard await wait(said.start - now) else { return }
            now = said.start
            let words = said.rough.split(separator: " ")
            let step = min(0.35, (said.end - said.start) / Double(words.count))
            if !voices.contains(said.speaker) { voices.append(said.speaker) }
            corrections.append(Task { [voices] in
                if await wait(0.8) { send(.voice(voices.firstIndex(of: said.speaker)!, late: 0.8), id) }
            })
            for n in 1...words.count {
                send(.level(said.speaker == 0 ? .random(in: 0.7...1) : .random(in: 0.25...0.45)), id)
                send(.line(line(i, id, text: words.prefix(n).joined(separator: " "), isFinal: false)), id)
                guard await wait(step) else { return }
                now += step
            }
            send(.level(0), id)
            corrections.append(Task { if await wait(2.5) { send(.line(line(i, id, text: said.text, isFinal: true)), id) } })
        }
    }

    public func stop() async {
        guard let id = recording else { return }
        recording = nil
        run(id, from: .finishingText)
    }

    // MARK: After Stop

    private func run(_ id: MeetingID, from first: Stage) {
        work?.cancel()
        corrections.forEach { $0.cancel() }
        corrections = []
        stuck[id] = nil
        work = Task { await afterStop(id, from: first) }
    }

    private func afterStop(_ id: MeetingID, from first: Stage) async {
        var before: [NoteItem] = []
        for stage in Stage.allCases.drop(while: { $0 != first }) {
            send(.stage(stage), id)
            switch stage {
            case .recording: break
            case .done where thinking > 0:
                for (step, share) in zip(WritingStep.allCases, [0.3, 0.3, 0.15, 0.25]) {
                    send(.writing(step), id)
                    guard await wait(thinking * share) else { return }
                }
                before.filter { i in Self.drafts.contains { $0.id == i.id } }.forEach { send(.itemRemoved($0.id), id) }
                for var draft in Self.drafts where !draft.replacedLater {
                    draft.said = draft.text
                    send(.item(item(draft, id, keeping: before)), id)
                }
                send(.summary(Self.summary), id)
            case .done:
                send(.summary(""), id)
                guard await wait(2.5) else { return }
                send(.summary(Self.summary), id)
                // As on the phone: notes show at once in the speaker's words, then a small model shortens them one by one.
                for draft in Self.drafts where !draft.replacedLater {
                    guard await wait(0.6) else { return }
                    guard var now = meetings[id]?.items.first(where: { $0.id == draft.id }), !now.textSetByUser else { continue }
                    now.text = draft.text       // only the title: the user may have changed the rest by now
                    send(.item(now), id)
                }
            case .finishingText:
                // Stopping early still gives the whole sample meeting.
                for i in script.indices { send(.line(line(i, id, text: script[i].text, isFinal: true)), id) }
                guard await wait(1.5) else { return }
            case .labellingSpeakers:
                guard await wait(2.4) else { return }
                guard let old = meetings[id] else { return }
                // Only who spoke changes here: words the user corrected stay.
                let heard = zip(old.lines, script.indices).map { l, i in var l = l; l.speaker = voice(script[i].speaker, line: i, id); l.speakerSetByUser = false; return l }
                let new = old.keepingChosenSpeakers(in: heard, speakers(id).map { new in old.speakers.first { $0.id == new.id } ?? new })
                for var item in old.items where item.ownerSetByUser {
                    guard case .speaker(let s) = item.owner, let person = old.speakers.first(where: { $0.id == s })?.name,
                          !new.speakers.contains(where: { $0.id == s && $0.name == person }) else { continue }
                    // Their voice is gone, so the task keeps the name as plain text instead of pointing at someone else.
                    item.owner = .person(person)
                    item.needsCheck = true
                    send(.item(item), id)
                }
                send(.speakers(new.speakers), id)
                new.lines.forEach { send(.line($0), id) }
            case .writingNotes:
                guard await wait(thinking > 0 ? 0 : 0.8) else { return }
                if failures > 0 {
                    failures -= 1
                    stuck[id] = "Writing notes stopped early"
                    return send(.failed(stage, message: stuck[id]!), id)
                }
                before = meetings[id]?.items ?? []
                if thinking > 0 { send(.summary(""), id); continue }
                before.filter { i in Self.drafts.contains { $0.id == i.id } }.forEach { send(.itemRemoved($0.id), id) }
                for draft in Self.drafts {
                    var early = draft
                    early.changedFrom = nil   // only the checks know what changed
                    early.check = false
                    send(.item(item(early, id, keeping: before)), id)
                    guard await wait(0.35) else { return }
                }
            case .checkingNotes where thinking > 0: break
            case .checkingNotes:
                guard await wait(1.2) else { return }
                for draft in Self.drafts { send(draft.replacedLater ? .itemRemoved(draft.id) : .item(item(draft, id, keeping: before)), id) }
                guard await wait(0.8) else { return }
            }
        }
    }

    public func retry(_ id: MeetingID) async { run(id, from: meetings[id]?.stage ?? .finishingText) }
    public func rewriteNotes(_ id: MeetingID) async { run(id, from: .writingNotes) }

    public func relabel(people count: Int, in id: MeetingID) async throws {
        people[id] = count
        run(id, from: .labellingSpeakers)
    }

    // MARK: Reading and editing

    public func events(_ id: MeetingID) async -> AsyncStream<MeetingEvent> {
        let (stream, out) = AsyncStream.makeStream(of: MeetingEvent.self)
        guard let m = meetings[id] else { out.finish(); return stream }
        out.yield(.title(m.title))
        out.yield(.speakers(m.speakers))
        m.lines.forEach { out.yield(.line($0)) }
        m.items.forEach { out.yield(.item($0)) }
        out.yield(.summary(m.summary))
        out.yield(.stage(m.stage))
        if let why = stuck[id] { out.yield(.failed(m.stage, message: why)) }
        let key = UUID()
        listeners[id, default: [:]][key] = out
        out.onTermination = { _ in Task { await self.forget(key, id) } }
        return stream
    }

    private func forget(_ key: UUID, _ id: MeetingID) { listeners[id]?[key] = nil }

    public func list() async throws -> [Meeting] { meetings.values.sorted { $0.startedAt > $1.startedAt } }
    public func delete(_ id: MeetingID) async throws { meetings[id] = nil }

    public func audio(_ id: MeetingID, from: TimeInterval, to: TimeInterval) async throws -> Data {
        let all = try Data(contentsOf: folder.appending(path: "meeting.pcm"), options: .mappedIfSafe)
        func byte(_ t: TimeInterval) -> Int { min(all.count, max(0, Int(t * 16000) * 2)) }
        return byte(from) < byte(to) ? Data(all[byte(from)..<byte(to)]) : Data()
    }

    public func markdown(_ id: MeetingID) async throws -> String { try meeting(id).markdown() }

    public func rename(_ speaker: SpeakerID, to name: String, in id: MeetingID) async throws {
        send(.speakers(try meeting(id).speakers.map { $0.id == speaker ? Speaker(id: $0.id, name: name, isWearer: $0.isWearer) : $0 }), id)
    }

    public func edit(_ line: TranscriptLine.ID, text: String, in id: MeetingID) async throws {
        guard var l = try meeting(id).lines.first(where: { $0.id == line }) else { throw Missing() }
        l.text = text; l.display = NameFixer.display(text, names: Self.names); l.doubtful = []
        send(.line(l), id)
    }

    public func update(_ id: MeetingID, _ change: @Sendable (Meeting) -> [MeetingEvent]) async throws { change(try meeting(id)).forEach { send($0, id) } }

    public func setDone(_ item: NoteItem.ID, _ done: Bool, in id: MeetingID) async throws { try change(item, id) { $0.isDone = done } }
    public func setOwner(_ item: NoteItem.ID, _ owner: Owner, in id: MeetingID) async throws {
        try change(item, id) { $0.owner = owner; $0.ownerSetByUser = true }
    }
    public func setDue(_ item: NoteItem.ID, _ date: Date?, in id: MeetingID) async throws {
        try change(item, id) { i in i.due = date.map { DueDate(spoken: i.due?.spoken ?? "", date: $0) } }
    }
    public func confirm(item: NoteItem.ID, in id: MeetingID) async throws {
        try change(item, id) { $0.needsCheck = false }
        let m = try meeting(id)
        guard let i = m.items.first(where: { $0.id == item }), let l = m.lines.first(where: { $0.id == i.line }) else { return }
        let quote = NameFixer.display(i.quote, names: Self.names)
        if l.doubtful.contains(where: quote.contains) { try await confirm(line: l.id, in: id) }
    }
    public func confirm(line: TranscriptLine.ID, in id: MeetingID) async throws {
        guard var l = try meeting(id).lines.first(where: { $0.id == line }) else { throw Missing() }
        l.doubtful = []
        send(.line(l), id)
    }

    private func change(_ item: NoteItem.ID, _ id: MeetingID, _ edit: (inout NoteItem) -> Void) throws {
        guard var i = try meeting(id).items.first(where: { $0.id == item }) else { throw Missing() }
        edit(&i)
        send(.item(i), id)
    }

    // MARK: Pieces

    private func meeting(_ id: MeetingID) throws -> Meeting {
        guard let m = meetings[id] else { throw Missing() }
        return m
    }

    private func send(_ event: MeetingEvent, _ id: MeetingID) {
        meetings[id]?.apply(event)
        listeners[id]?.values.forEach { $0.yield(event) }
    }

    /// False when cancelled, so callers stop instead of racing ahead.
    private func wait(_ seconds: TimeInterval) async -> Bool {
        (try? await Task.sleep(for: .seconds(max(0, seconds) / speed))) != nil
    }

    private func line(_ i: Int, _ id: MeetingID, text: String, isFinal: Bool) -> TranscriptLine {
        let s = script[i]
        return TranscriptLine(id: lineIDs[id]![i], start: s.start, end: s.end, speaker: nil, text: text, display: isFinal ? s.display : nil, isFinal: isFinal,
                              doubtful: isFinal ? s.doubtful : [])
    }

    private func speakers(_ id: MeetingID) -> [Speaker] {
        (0..<(people[id] ?? 3)).map { Speaker(id: $0, name: $0 < 3 ? Self.names[$0] : "Speaker \($0 + 1)", isWearer: $0 == 0) }
    }

    /// Asking for fewer people merges voices; asking for more splits the Vikram line off.
    private func voice(_ speaker: Int, line: Int, _ id: MeetingID) -> Int {
        let count = people[id] ?? 3
        return count > 3 && line == 25 ? 3 : min(speaker, count - 1)
    }

    /// The user's edits win over a rewrite. The sample wording never changes, so dates and confirmed checks are kept too.
    private func item(_ d: Draft, _ id: MeetingID, keeping before: [NoteItem]) -> NoteItem {
        var owner = d.owner
        if case .speaker(let s) = owner, let lines = meetings[id]?.lines {
            // Whoever the lines say now, as the user may have corrected them.
            let own = script[d.line].speaker == s ? d.line : script.firstIndex { $0.speaker == s }!
            owner = lines[own].speaker.map(Owner.speaker) ?? .open
        }
        let due = d.due.map { DueDate(spoken: $0.spoken, date: date($0.when, from: meetings[id]!.startedAt)) }
        var new = NoteItem(id: d.id, kind: d.kind, about: d.about, text: d.said ?? NameFixer.display(d.quote, names: Self.names), owner: owner, due: due, quote: d.quote,
                        line: lineIDs[id]![d.line], time: script[d.line].start, changedFrom: d.changedFrom, needsCheck: d.check)
        if let old = before.first(where: { $0.kind == d.kind && $0.about == d.about }) {
            new.isDone = old.isDone
            new.due = old.due
            new.needsCheck = old.needsCheck
            new.isRemoved = old.isRemoved
            if old.textSetByUser { new.text = old.text; new.textSetByUser = true }
            if old.ownerSetByUser { new.owner = old.owner; new.ownerSetByUser = true }
        }
        return new
    }

    private func date(_ due: Due, from start: Date) -> Date? {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        let today = cal.startOfDay(for: start)
        switch due {
        case .coming(let day): return cal.nextDate(after: today, matching: DateComponents(weekday: day), matchingPolicy: .nextTime)
        case .followingWeek(let day):
            let monday = cal.dateInterval(of: .weekOfYear, for: today)!.end
            return cal.date(byAdding: .day, value: (day + 5) % 7, to: monday)
        }
    }

    static let names = ["Priya", "Rahul", "Neha"]
    static let summary = "The launch moves from 15 March to 22 March. The ads budget is ₹2,50,000. Rahul builds the landing page by Friday, and Priya tests the app by Thursday. Nobody has taken the feedback deck yet."

    static let drafts: [Draft] = [
        Draft(kind: .decision, about: "launch date", text: "Launch on 15 March", line: 6, quote: "launch पंद्रह march को होगा", replacedLater: true),
        Draft(kind: .action, about: "landing page", text: "Build the landing page", line: 7, quote: "landing page मैं बना दूंगा friday तक", owner: .speaker(1), due: ("friday तक", .coming(weekday: 6))),
        Draft(kind: .decision, about: "ads budget", text: "Ads budget is ₹2,50,000", line: 11, quote: "ads budget दो लाख पचास हज़ार final"),
        Draft(kind: .action, about: "vendor contract", text: "Get the vendor contract signed", line: 12, quote: "sign करवा लूंगी अगले शुक्रवार तक", owner: .speaker(2), due: ("अगले शुक्रवार तक", .followingWeek(weekday: 6))),
        Draft(kind: .dropped, about: "referral program", text: "Referral program", line: 15, quote: "हां छोड़ो referral अभी नहीं करते"),
        Draft(kind: .action, about: "feedback deck", text: "Make a customer feedback deck for investors", line: 17, quote: "कोई बना देगा", said: "customer feedback का एक deck भी चाहिए investors के लिए कोई बना देगा"),
        Draft(kind: .decision, about: "beta users", text: "500 beta users for testing", line: 20, quote: "हां पांच सौ beta users done", check: true),
        Draft(kind: .action, about: "app testing", text: "Test the app", line: 21, quote: "app testing राहुल तुम कर लोगे wednesday तक", owner: .speaker(1), due: ("wednesday तक", .coming(weekday: 4)), replacedLater: true),
        Draft(kind: .question, about: "intern", text: "Hire an intern for social media?", line: 23, quote: "एक intern hire करना चाहिए क्या social media के लिए"),
        Draft(kind: .point, about: "vendor legal team", text: "Vikram’s legal team is slow", line: 25, quote: "उनका legal team slow है"),
        Draft(kind: .decision, about: "launch date", text: "Launch on 22 March", line: 26, quote: "launch बाईस march कर देते हैं", said: "15 March को तो होली के आस पास है launch 22 March कर देते हैं", changedFrom: "15 March"),
        Draft(kind: .action, about: "app testing", text: "Test the app", line: 30, quote: "testing मैं कर लेती हूं thursday तक", owner: .speaker(0), due: ("thursday तक", .coming(weekday: 5)), changedFrom: "Rahul, Wednesday"),
    ]

    private static let rough: [Int: String] = [
        2: "और मैं निहार marketing और vendors",
        6: "done तो launch पंद्रह मौज को होगा",
        20: "हां पचास beta users done",
        26: "अच्छा एक minute पंद्रह मौज को तो होली के आस पास है launch बाईस मौज कर देते हैं",
        30: "ठीक है testing में कर लेती हूं",
    ]

    private static func load(_ file: URL) -> [Said] {
        let rows = try! JSONDecoder().decode([[String]].self, from: Data(contentsOf: file))   // bundled file
        let starts = rows.map { row in row[0].split(separator: ":").reduce(0) { $0 * 60 + Double($1)! } }
        return rows.enumerated().map { i, row in
            let next = i + 1 < rows.count ? starts[i + 1] : starts[i] + 4
            return Said(start: starts[i], end: max(starts[i] + 1, next - 0.6), speaker: names.firstIndex(of: row[1])!,
                        rough: rough[i] ?? row[3], text: row[3], display: NameFixer.display(row[3], names: names), doubtful: i == 20 ? ["500"] : [])
        }
    }
}
