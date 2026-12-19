import Foundation
import MeetCore
import os

/// Everything behind the screens, on the phone: records, writes the text live, then finds who spoke and the notes.
public actor LocalEngine: MeetingEngine {
    struct Saved: Codable {
        var meeting: Meeting
        var names: [String]
        var language: SpokenLanguage?
        var words: [Word] = []
        var voices: Voices?
        var people: Int?
        var voiceOf: [SpeakerID: Int] = [:]     // which of the model's voices each speaker is, so a name follows the voice
        var edited: Set<UUID> = []      // lines the user rewrote: never rebuilt from the recording
        var stuck: String?
    }
    struct Missing: Error {}

    private let speech: any SpeechModel, english: (any SpeechModel)?, speakers: any SpeakerModel, source: any AudioSource, folder: URL
    private var all: [MeetingID: Saved] = [:]
    private var listeners: [MeetingID: [UUID: AsyncStream<MeetingEvent>.Continuation]] = [:]
    private var recording: MeetingID?, stopping = false
    private var text: [MeetingID: Task<[Word]?, Never>] = [:], voices: [MeetingID: Task<Voices?, Never>] = [:]     // running since Start
    private var work: (id: MeetingID, task: Task<Void, Never>)?
    private let writer: (any NotesModel)?
    private var thinking: (id: MeetingID, task: Task<Void, Never>)?, waiting: [MeetingID] = []     // for the notes model
    private var written = 0.0       // seconds of the recording that are text already
    private let log = Logger(subsystem: "app.meetwatcher", category: "engine")

    public init(_ parts: Parts, folder: URL = .applicationSupportDirectory.appending(path: "Meetings")) {
        speech = parts.hindiAndEnglish; english = parts.english; speakers = parts.speakers; writer = parts.notes; source = parts.listening
        var dir = folder
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true      // otherwise iOS itself could upload the recordings
        try? dir.setResourceValues(values)
        self.folder = dir
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] {
            guard var s = Self.open(dir.appending(path: name)) else { continue }
            if s.meeting.stage != .done, s.stuck == nil { s.stuck = "The app closed before the notes were ready." }
            if s.meeting.stage == .recording { s.meeting.stage = .finishingText }
            if s.meeting.summary == "" {      // closed while the notes model was reading
                s.meeting.summary = nil; s.meeting.stage = .writingNotes; s.stuck = "The app closed before the notes were ready."
            }
            all[s.meeting.id] = s
        }
    }

    private static func open(_ folder: URL) -> Saved? {
        let file = folder.appending(path: "meeting.json"), sound = folder.appending(path: "audio.pcm").path
        if let data = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: data) { return s }
        // The notes can't be read, but the recording can: "Try again" writes them anew.
        guard let id = UUID(uuidString: folder.lastPathComponent), let about = try? FileManager.default.attributesOfItem(atPath: sound), about[.size] as? Int ?? 0 > 0 else { return nil }
        try? FileManager.default.moveItem(at: file, to: folder.appending(path: "meeting-unreadable.json"))
        return Saved(meeting: Meeting(id: id, title: "", startedAt: about[.creationDate] as? Date ?? .now, stage: .finishingText), names: [], stuck: "The notes couldn’t be opened, but the recording is safe.")
    }

    public func languages() async -> [SpokenLanguage] { await english?.isHere() == true ? [.english, .hindiAndEnglish] : [.hindiAndEnglish] }

    /// The model for both languages also does English on a phone without the English one.
    private func model(_ language: SpokenLanguage?) async -> any SpeechModel {
        if language == .english, let english, await english.isHere() { english } else { speech }
    }

    /// The first load on a new phone is slow, so the app calls this at launch and not when Record is pressed.
    /// Recording works before that too: the sound is kept and the text catches up.
    public func warmUp() async throws { try await warmUp(for: .hindiAndEnglish) }
    public func warmUp(for language: SpokenLanguage) async throws {
        let t = Date()
        do { try await model(language).load(); note("speech model ready for \(language.rawValue), the English one is on this phone: \(await english?.isHere() ?? false)", since: t) } catch { log.error("speech model: \(error)"); throw error }
        Task {
            do { try await speakers.load(); note("speaker model ready", since: t) } catch { log.error("speaker model: \(error)") }
        }
    }

    /// Speed and memory, for testing on a real phone. Never anything that was said.
    private func note(_ what: String, since: Date) {
        #if os(iOS)
        let left = os_proc_available_memory() / 1_000_000
        #else
        let left = 0
        #endif
        log.notice("MEASURE \(what, privacy: .public): \(-since.timeIntervalSinceNow, format: .fixed(precision: 1)) s, \(left) MB left")
    }

    private func path(_ id: MeetingID, _ name: String) -> URL { folder.appending(path: id.uuidString).appending(path: name) }
    private func audioFile(_ id: MeetingID) -> URL { path(id, "audio.pcm") }

    /// Seconds of sound on disk.
    private func recorded(_ id: MeetingID) -> Double {
        Double((try? FileManager.default.attributesOfItem(atPath: audioFile(id).path)[.size] as? Int) ?? 0) / 32000
    }

    private func save(_ id: MeetingID) {
        guard let s = all[id] else { return }
        do { try JSONEncoder().encode(s).write(to: path(id, "meeting.json"), options: .atomic) } catch { log.error("save: \(error)") }
    }

    // MARK: Recording

    public func start(title: String, names: [String]) async throws -> MeetingID { try await start(title: title, names: names, language: .hindiAndEnglish) }
    public func start(title: String, names: [String], language: SpokenLanguage) async throws -> MeetingID {
        guard recording == nil else { throw CocoaError(.featureUnsupported) }
        let id = MeetingID()
        recording = id
        thinking?.task.cancel()     // the live text comes first; this meeting is read again after the recording
        do {
            try FileManager.default.createDirectory(at: path(id, ""), withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: audioFile(id).path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            all[id] = Saved(meeting: Meeting(id: id, title: title, startedAt: .now), names: names, language: language)
            save(id)
            try await source.start(into: audioFile(id)) { level in Task { await self.send(.level(level), id) } }
        } catch {
            recording = nil
            all[id] = nil
            try? FileManager.default.removeItem(at: path(id, ""))
            think()     // it was stopped for this recording
            throw error
        }
        // There is one model of each kind, so the live text waits until the last meeting is finished. The recording never waits.
        let last = work?.task
        text[id] = Task { await last?.value; return await write(id) }
        voices[id] = Task { await last?.value; return await follow(id) }
        return id
    }

    /// Reads the recording from disk as it grows. A slow phone or a model still loading only makes the text late: no sound is lost.
    /// Nil when the model failed; the whole text is then written again after Stop.
    private func write(_ id: MeetingID) async -> [Word]? {
        do {
            var speech = await model(all[id]?.language)
            try await speech.begin()
            var audio = try PCMReader(audioFile(id)), shown = Shown(), told = 0.0
            written = 0
            while true {
                do {
                    let ended = recording != id
                    if let samples = try audio.next(2560, whole: !ended) {       // seven of these are one step of the model
                        show(try await speech.hear(samples), &shown, id, sure: await speech.sure())
                        written += Double(samples.count) / 16000
                        if written - told >= 30 {
                            told = written
                            note("text done up to \(Int(written)) s, \(Int(recorded(id) - written)) s behind", since: all[id]?.meeting.startedAt ?? .now)
                        }
                    } else if ended {
                        let words = try await speech.end()
                        show(words, &shown, id)
                        return words
                    } else {
                        try await Task.sleep(for: .milliseconds(100))
                    }
                } catch is NotEnglish {
                    // From the start again with the model that knows both. It catches up fast.
                    log.notice("not English, so hearing it again")
                    all[id]?.language = .hindiAndEnglish
                    speech = self.speech
                    try await speech.begin()
                    audio = try PCMReader(audioFile(id))
                    (written, told) = (0, 0)
                }
            }
        } catch {
            log.error("text: \(error)")
            return nil
        }
    }

    /// Follows who is speaking, for the dots. It also does the work that Stop would otherwise wait for.
    /// Nil when the model failed; the voices are then found again after Stop.
    private func follow(_ id: MeetingID) async -> Voices? {
        do {
            try await model(all[id]?.language).load()     // the text comes first
            try await speakers.begin()
            let audio = try PCMReader(audioFile(id))
            var live = LiveVoices(), labelled = 0.0
            while true {
                // The text comes first: a busy or hot phone finds the voices later, at the latest after Stop.
                let ended = recording != id, busy = recorded(id) - written > 2.5 || ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
                if ended || !busy, let samples = try audio.next(3840, whole: !ended) {
                    let v = try await speakers.hear(samples), upTo = Double(v.likely.count / Voices.count) * Voices.step
                    guard upTo > labelled, recording == id else { continue }
                    labelled = upTo
                    for (voice, late) in live.new(in: v) { send(.voice(voice, late: late + recorded(id) - upTo), id) }
                } else if ended {
                    break
                } else {
                    try await Task.sleep(for: .milliseconds(50))
                }
            }
            return try await speakers.end()
        } catch {
            log.error("voices: \(error)")
            return nil
        }
    }

    private struct Shown { var until = 0.0; var growing: UUID?; var text = "" }

    private func show(_ words: [Word], _ shown: inout Shown, _ id: MeetingID, sure: Double? = nil) {
        let rest = Array(words.drop { $0.start < shown.until })
        guard !rest.isEmpty else { return }
        if shown.until == 0, shown.growing == nil { note("first words on screen", since: all[id]?.meeting.startedAt ?? .now) }
        let names = all[id]?.names ?? []
        let ranges = Lines.cut(rest)
        let done = sure.map { sure in ranges.dropLast().prefix { rest[$0.upperBound - 1].end <= sure }.count } ?? ranges.count
        // What can still change stays one growing line.
        for (n, r) in (ranges.prefix(done) + (done < ranges.count ? [ranges[done].lowerBound..<rest.count] : [])).enumerated() {
            let final = n < done, text = Lines.text(rest[r]), key = shown.growing ?? UUID()
            guard final || key != shown.growing || text != shown.text else { continue }
            shown.text = text
            send(.line(TranscriptLine(id: key, start: rest[r.lowerBound].start, end: rest[r.upperBound - 1].end, speaker: nil, text: text,
                                      display: final ? NameFixer.display(text, names: names) : nil, isFinal: final)), id)
            shown.growing = final ? nil : key
            if final { shown.until = rest[r.upperBound - 1].end }
        }
    }

    public func stop() async {
        guard let id = recording, !stopping else { return }      // a double tap
        stopping = true
        await source.stop()
        stopping = false
        recording = nil
        run(id, from: .finishingText)
    }

    // MARK: After Stop

    private func run(_ id: MeetingID, from first: Stage) {
        let before = work
        if before?.id == id { before?.task.cancel() }
        all[id]?.stuck = nil
        let stopped = Date()
        waiting.removeAll { $0 == id }
        if thinking?.id == id { thinking?.task.cancel() }
        work = (id, Task {
            await before?.task.value
            for stage in Stage.allCases.drop(while: { $0 != first }) where !Task.isCancelled {
                send(.stage(stage), id)
                do {
                    switch stage {
                    case .recording, .checkingNotes, .done: break
                    case .finishingText: try await finishText(id)
                    case .labellingSpeakers: try await label(id)
                    case .writingNotes: writeNotes(id)
                    }
                    save(id)
                    note("after Stop, \(stage.rawValue)", since: stopped)
                } catch {
                    if Task.isCancelled { return }      // "Try again" was tapped twice: the second run goes on
                    let why = stage == .finishingText ? "The text couldn’t be finished." : "The speakers couldn’t be found."
                    log.error("\(stage.rawValue): \(error)")
                    all[id]?.stuck = why
                    save(id)
                    return send(.failed(stage, message: why), id)
                }
            }
            if !Task.isCancelled, all[id]?.meeting.summary == "" { waiting.append(id) }
            think()
        })
    }

    /// The notes model reads a finished meeting and brings its to-dos, decisions and summary together. Until then the summary is "" and the transcript is there to read.
    /// One meeting at a time, the newest first, and never during a recording: the live text comes first.
    private func think() {
        guard let writer, recording == nil, thinking == nil, let id = waiting.last, let s = all[id] else { return }
        let m = s.meeting, names = known(s)
        thinking = (id, Task {
            let t = Date()
            var answer: ModelNotes?
            do { answer = try await writer.notes(of: m, names: names) { step in Task { await self.tell(step, id) } } } catch { log.error("notes: \(error)") }
            thinking = nil
            if !Task.isCancelled, all[id] != nil {
                waiting.removeAll { $0 == id }
                // Without an answer, the phrase rules still find something.
                put(answer?.items(for: m, names: names) ?? found(in: m, names: names), id)
                var checked = m
                checked.items = all[id]?.meeting.items ?? []
                var summary = answer.flatMap { SummaryChecker.keep($0.summary, of: checked, names: names) }
                for s in m.speakers where s.isUnnamed {      // named meanwhile
                    if let now = all[id]?.meeting.speakers.first(where: { $0.id == s.id })?.name { summary = summary?.replacingOccurrences(of: s.name, with: now) }
                }
                send(.summary(summary), id)
                save(id)
                note("notes", since: t)
            }
            think()
        })
    }

    private func tell(_ step: WritingStep, _ id: MeetingID) {
        if thinking?.id == id, all[id]?.meeting.summary == "" { send(.writing(step), id) }
    }

    private func finishText(_ id: MeetingID) async throws {
        var words = await text.removeValue(forKey: id)?.value
        if words == nil {
            let first = await model(all[id]?.language)
            do { words = try await read(id, with: first) } catch where all[id]?.language == .english && !Task.isCancelled {
                log.error("english: \(error)")
                all[id]?.language = .hindiAndEnglish
                words = try await read(id, with: speech)
            }
        }
        // Nobody spoke Hindi after all, and the English model is better at names, dates and sentences.
        if all[id]?.language != .english, let said = words, said.count >= 5, !said.contains(where: { $0.text.isHindi }), let english, await english.isHere(),
           let better = try? await read(id, with: english), !better.isEmpty {
            all[id]?.language = .english
            words = better
        }
        try Task.checkCancellation()
        all[id]?.words = words ?? []
        all[id]?.voices = nil
        rebuild(id)
    }

    private func read(_ id: MeetingID, with speech: any SpeechModel) async throws -> [Word] {
        try await speech.begin()
        let audio = try PCMReader(audioFile(id))
        while let samples = try audio.next(160_000) {
            try Task.checkCancellation()
            _ = try await speech.hear(samples)
        }
        return try await speech.end()
    }

    private func label(_ id: MeetingID) async throws {
        var v = await voices.removeValue(forKey: id)?.value       // also when nothing was said: the next meeting needs the same model
        if all[id]?.voices == nil, all[id]?.words.isEmpty == false {
            if v == nil {
                try await speakers.begin()
                let audio = try PCMReader(audioFile(id))
                while let samples = try audio.next(160_000) {
                    try Task.checkCancellation()
                    _ = try await speakers.hear(samples)
                }
                v = try await speakers.end()
            }
            all[id]?.voices = v
        }
        rebuild(id)
    }

    /// Makes the lines again from the words, now with who said them. Lines the user rewrote stay whole.
    private func rebuild(_ id: MeetingID) {
        guard let s = all[id] else { return }
        let old = s.meeting.lines, kept = old.filter { s.edited.contains($0.id) }
        let words = s.words.filter { w in !kept.contains { $0.start <= w.start && w.start < $0.end } }
        let voice = s.voices.map { Lines.voices(words, $0, people: s.people) } ?? []
        var new = Lines.cut(words, voice: voice).map { r -> (TranscriptLine, Int?) in
            let text = Lines.text(words[r]), start = words[r.lowerBound].start, same = old.first { $0.start == start }
            return (TranscriptLine(id: same?.id ?? UUID(), start: start, end: words[r.upperBound - 1].end, speaker: nil, text: text,
                                   display: NameFixer.display(text, names: s.names), isFinal: true), voice.isEmpty ? nil : voice[r.lowerBound])
        }
        new += kept.map { l in
            let inside = s.words.filter { l.start <= $0.start && $0.start < l.end }
            let votes = s.voices.map { Lines.voices(inside, $0, people: s.people).compactMap { $0 } } ?? []
            return (l, Dictionary(grouping: votes) { $0 }.max { $0.value.count < $1.value.count }?.key)
        }
        new.sort { $0.0.start < $1.0.start }

        // People are numbered in the order they first speak.
        var number: [Int: SpeakerID] = [:]
        for v in new.compactMap(\.1) where number[v] == nil { number[v] = number.count }
        for i in new.indices { new[i].0.speaker = new[i].1.map { number[$0]! } }
        var lines = new.map(\.0)
        if let v = s.voices, !number.isEmpty {
            let wearer = Lines.wearer(v, among: Array(number.keys)), said = Introductions.find(in: lines, names: s.names)
            let voices = number.sorted { $0.value < $1.value }.map { voice, n in
                let before = s.meeting.speakers.first { s.voiceOf[$0.id] == voice && !$0.isUnnamed }?.name
                return Speaker(id: n, name: before ?? said[n] ?? "Speaker \(n + 1)", isWearer: voice == wearer)
            }
            let people: [Speaker]
            (lines, people) = s.meeting.keepingChosenSpeakers(in: lines, voices)
            for var item in s.meeting.items where item.ownerSetByUser {
                guard case .speaker(let sp) = item.owner, let name = s.meeting.speakers.first(where: { $0.id == sp })?.name else { continue }
                if let same = s.voiceOf[sp].flatMap({ number[$0] }) ?? people.first(where: { $0.name == name })?.id {
                    item.owner = .speaker(same)
                } else {    // their voice is gone, so the task keeps the name instead of pointing at someone else
                    item.owner = .person(name); item.needsCheck = true
                }
                send(.item(item), id)
            }
            all[id]?.voiceOf = Dictionary(uniqueKeysWithValues: number.map { ($1, $0) })
            send(.speakers(people), id)
        }
        let ids = Set(lines.map(\.id))
        for l in old where !ids.contains(l.id) { send(.lineRemoved(l.id), id) }
        for l in lines where !old.contains(l) { send(.line(l), id) }
    }

    private func writeNotes(_ id: MeetingID) {
        guard let s = all[id] else { return }
        if writer != nil, !s.meeting.lines.isEmpty { return send(.summary(""), id) }      // the notes model finds them, see `think`
        put(found(in: s.meeting, names: known(s)), id)
        send(.summary(nil), id)
    }

    /// The phrase rules, for when there is no notes model or it fails.
    private func found(in m: Meeting, names: [String]) -> [NoteItem] {
        let raw = NoteFinder(lines: m.lines, speakers: m.speakers, names: names).find()
        return NoteChecker(lines: m.lines, speakers: m.speakers, names: names, meeting: m.startedAt).check(raw)
    }

    private func put(_ checked: [NoteItem], _ id: MeetingID) {
        guard let s = all[id] else { return }
        let items = NoteChecker.keepingEdits(from: s.meeting.items, in: checked, names: known(s)), ids = Set(items.map(\.id))
        for i in s.meeting.items where !ids.contains(i.id) { send(.itemRemoved(i.id), id) }
        items.forEach { send(.item($0), id) }
    }

    private func known(_ s: Saved) -> [String] {
        s.names + s.meeting.speakers.filter { !$0.isUnnamed && !s.names.contains($0.name) }.map(\.name)
    }

    public func retry(_ id: MeetingID) async { run(id, from: all[id]?.meeting.stage ?? .finishingText) }
    public func rewriteNotes(_ id: MeetingID) async { run(id, from: .writingNotes) }
    public func relabel(people: Int, in id: MeetingID) async throws {
        all[id]?.people = people
        run(id, from: .labellingSpeakers)
    }

    // MARK: Reading and editing

    public func events(_ id: MeetingID) async -> AsyncStream<MeetingEvent> {
        let (stream, out) = AsyncStream.makeStream(of: MeetingEvent.self)
        guard let s = all[id] else { out.finish(); return stream }
        out.yield(.title(s.meeting.title))
        out.yield(.speakers(s.meeting.speakers))
        s.meeting.lines.forEach { out.yield(.line($0)) }
        s.meeting.items.forEach { out.yield(.item($0)) }
        out.yield(.summary(s.meeting.summary))
        out.yield(.stage(s.meeting.stage))
        if let why = s.stuck { out.yield(.failed(s.meeting.stage, message: why)) }
        let key = UUID()
        listeners[id, default: [:]][key] = out
        out.onTermination = { _ in Task { await self.forget(key, id) } }
        return stream
    }

    private func forget(_ key: UUID, _ id: MeetingID) { listeners[id]?[key] = nil }

    private func send(_ event: MeetingEvent, _ id: MeetingID) {
        all[id]?.meeting.apply(event)
        listeners[id]?.values.forEach { $0.yield(event) }
    }

    public func list() async throws -> [Meeting] { all.values.map(\.meeting).sorted { $0.startedAt > $1.startedAt } }

    public func delete(_ id: MeetingID) async throws {
        if recording == id { await source.stop(); recording = nil }
        if work?.id == id {
            work?.task.cancel()
            await work?.task.value
        }
        waiting.removeAll { $0 == id }
        if thinking?.id == id {
            thinking?.task.cancel()
            await thinking?.task.value
        }
        _ = await text.removeValue(forKey: id)?.value
        _ = await voices.removeValue(forKey: id)?.value
        all[id] = nil
        try FileManager.default.removeItem(at: path(id, ""))
    }

    public func audio(_ id: MeetingID, from: TimeInterval, to: TimeInterval) async throws -> Data {
        let file = try FileHandle(forReadingFrom: audioFile(id)), start = max(0, Int(from * 16000)), end = Int(to * 16000)
        defer { try? file.close() }
        guard start < end else { return Data() }
        try file.seek(toOffset: UInt64(start * 2))
        return try file.read(upToCount: (end - start) * 2) ?? Data()
    }

    public func markdown(_ id: MeetingID) async throws -> String { try meeting(id).markdown() }

    public func rename(_ speaker: SpeakerID, to name: String, in id: MeetingID) async throws {
        send(.speakers(try meeting(id).speakers.map { $0.id == speaker ? Speaker(id: $0.id, name: name, isWearer: $0.isWearer) : $0 }), id)
        save(id)
    }

    public func edit(_ line: TranscriptLine.ID, text: String, in id: MeetingID) async throws {
        all[id]?.edited.insert(line)
        try change(line: line, id) { $0.text = text; $0.display = NameFixer.display(text, names: self.all[id]?.names ?? []); $0.doubtful = [] }
    }

    public func update(_ id: MeetingID, _ change: @Sendable (Meeting) -> [MeetingEvent]) async throws {
        change(try meeting(id)).forEach { send($0, id) }
        save(id)
    }

    public func setDone(_ item: NoteItem.ID, _ done: Bool, in id: MeetingID) async throws { try change(item, id) { $0.isDone = done } }
    public func setOwner(_ item: NoteItem.ID, _ owner: Owner, in id: MeetingID) async throws {
        try change(item, id) { $0.owner = owner; $0.ownerSetByUser = true }
    }
    public func setDue(_ item: NoteItem.ID, _ date: Date?, in id: MeetingID) async throws {
        try change(item, id) { i in i.due = date.map { DueDate(spoken: i.due?.spoken ?? "", date: $0) } }
    }
    public func confirm(item: NoteItem.ID, in id: MeetingID) async throws { try change(item, id) { $0.needsCheck = false } }
    public func confirm(line: TranscriptLine.ID, in id: MeetingID) async throws { try change(line: line, id) { $0.doubtful = [] } }

    private func change(_ item: NoteItem.ID, _ id: MeetingID, _ edit: (inout NoteItem) -> Void) throws {
        guard var i = try meeting(id).items.first(where: { $0.id == item }) else { throw Missing() }
        edit(&i)
        send(.item(i), id)
        save(id)
    }

    private func change(line: TranscriptLine.ID, _ id: MeetingID, _ edit: (inout TranscriptLine) -> Void) throws {
        guard var l = try meeting(id).lines.first(where: { $0.id == line }) else { throw Missing() }
        edit(&l)
        send(.line(l), id)
        save(id)
    }

    private func meeting(_ id: MeetingID) throws -> Meeting {
        guard let s = all[id] else { throw Missing() }
        return s.meeting
    }
}

extension LocalEngine.Saved {
    /// A default value does not make a field optional for Swift, so one new field would hide every older meeting.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(meeting: try c.decode(Meeting.self, forKey: .meeting), names: try c.decodeIfPresent([String].self, forKey: .names) ?? [])
        language = try c.decodeIfPresent(SpokenLanguage.self, forKey: .language)
        words = try c.decodeIfPresent([Word].self, forKey: .words) ?? []
        voices = try c.decodeIfPresent(Voices.self, forKey: .voices)
        people = try c.decodeIfPresent(Int.self, forKey: .people)
        voiceOf = try c.decodeIfPresent([SpeakerID: Int].self, forKey: .voiceOf) ?? [:]
        edited = try c.decodeIfPresent(Set<UUID>.self, forKey: .edited) ?? []
        stuck = try c.decodeIfPresent(String.self, forKey: .stuck)
    }
}
