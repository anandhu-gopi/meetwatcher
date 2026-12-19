import MeetCore
import MeetEngine
import SwiftUI

/// Turns engine events into what is on screen. Every edit goes to the engine first and comes back as an event.
@Observable
final class MeetingModel {
    enum Screen { case home, live, work, failed, notes }
    enum Tab: String, CaseIterable { case summary = "Summary", todos = "To-dos", timeline = "Timeline", transcript = "Transcript" }

    let isSample: Bool
    let player: Player
    let pulse = Pulse()
    let dots = Field()
    private(set) var meeting: Meeting?
    private(set) var last: Meeting?
    private(set) var failed: Stage?
    var names: [String] = []
    private(set) var languages: [SpokenLanguage] = []
    var language = UserDefaults.standard.string(forKey: "language").flatMap(SpokenLanguage.init) ?? .hindiAndEnglish {
        didSet {
            guard language != oldValue else { return }
            UserDefaults.standard.set(language.rawValue, forKey: "language")
            getReady()
        }
    }
    var tab = Tab.summary {
        didSet {
            guard tab != oldValue else { return }
            finishEditing()
            areNotesReady = false
        }
    }
    private(set) var writing: WritingStep?           // what the notes model is doing, when it says so
    private(set) var writingSince: Date?
    private(set) var landing: Date?                  // the dots are turning into the summary since then
    private(set) var areNotesReady = false           // they came while another tab was open
    var problem: String?
    var isMicOff = false
    private(set) var loadingSince: Date? = .now      // nil = ready; until then no text can appear
    var ask: NameQuestion?
    var twins: (voice: Speaker, known: Speaker)?     // two voices about to have the same name
    private(set) var editing: Editing?
    private(set) var removed: NoteItem?              // can still be undone
    private(set) var notesAreOld = false             // the transcript was changed after the notes were written

    private(set) var doubts: [WordFix] = []          // words that may be misheard, best first

    private let engine: any MeetingEngine
    private var checking: Task<Void, Never>?
    private var reading: Task<Void, Never>?          // gives time to read what the notes model is doing
    private var nextStep: WritingStep?
    private var following: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    private var isStarting = false
    private(set) var isStopping = false
    private var isReading = false   // looking at the transcript although the notes didn’t finish

    init(engine: any MeetingEngine, isSample: Bool) {
        self.engine = engine
        self.isSample = isSample
        player = Player(engine: engine)
        Task { last = try? await engine.list().first }   // also after a restart or a crash
        Task {
            languages = await engine.languages()
            if languages.contains(language) { getReady() } else { language = .hindiAndEnglish }
        }
    }

    /// A load that is no longer wanted still finishes, so switching back does not start it again.
    private func getReady() {
        loadingSince = .now
        Task { [language] in
            do {
                try await engine.warmUp(for: language)
                if language == self.language { loadingSince = nil }
            } catch {
                if language == self.language { problem = "The speech model couldn’t load. Close the app and open it again." }
            }
        }
    }

    var screen: Screen {
        guard let meeting else { return .home }
        if failed != nil { return isReading ? .notes : .failed }
        return switch meeting.stage {
        case .recording: .live
        case .done: isWriting && !isReading ? .work : .notes
        default: .work
        }
    }

    /// The transcript is ready, and the notes model is working on the rest.
    var isWriting: Bool { meeting?.summary == "" && [.writingNotes, .checkingNotes, .done].contains(meeting?.stage) }

    /// The phone must not lock now: iOS stops the models when it does.
    var isWorking: Bool { screen == .work || isWriting }

    // MARK: Actions

    func start() {
        guard !isStarting else { return }
        isStarting = true
        names.forEach(WordMemory.learn)
        Task {
            defer { isStarting = false }
            do {
                let id = try await engine.start(title: "", names: names, language: language)
                pulse.start()
                show(Meeting(id: id, title: "", startedAt: .now))
            } catch is MicrophoneRefused {
                isMicOff = true
            } catch {
                problem = "Recording couldn’t start."
            }
        }
    }

    /// Once: a second Stop would transcribe the whole recording again.
    func stop() {
        guard !isStopping else { return }
        isStopping = true
        Task { await engine.stop() }
    }
    func retry() { if let id = meeting?.id { Task { await engine.retry(id) } } }
    func readTranscript() {
        tab = .transcript
        isReading = true
    }
    func reopenLast() { if let last { show(last) } }

    func goHome() {
        finishEditing()
        following?.cancel()
        player.close()
        meeting = nil
        failed = nil
        doubts = []
        stopWriting()
        Task { last = try? await engine.list().first }
    }

    func relabel(people: Int) {
        finishEditing()
        player.close()
        tab = .transcript
        edit { try await $0.relabel(people: people, in: $1) }
    }
    func rewriteNotes() {
        guard let id = meeting?.id else { return }
        finishEditing()
        player.close()
        notesAreOld = false
        Task { await saving?.value; await engine.rewriteNotes(id) }
    }
    func setDone(_ item: NoteItem, _ done: Bool) { edit { try await $0.setDone(item.id, done, in: $1) } }
    func setOwner(_ item: NoteItem, _ owner: Owner) { edit { try await $0.setOwner(item.id, owner, in: $1) } }
    func setDue(_ item: NoteItem, _ date: Date?) { edit { try await $0.setDue(item.id, date, in: $1) } }
    func confirm(_ item: NoteItem) { edit { try await $0.confirm(item: item.id, in: $1) } }
    func confirm(_ line: TranscriptLine) { edit { try await $0.confirm(line: line.id, in: $1) } }

    // MARK: Who said what

    func setSpeaker(of line: TranscriptLine, to speaker: SpeakerID) {
        guard speaker != line.speaker else { return }
        notesAreOld = true
        update { $0.changingSpeaker(of: line.id, to: speaker) }
    }
    func setSpeaker(of line: TranscriptLine, toPerson name: String) {
        notesAreOld = true
        update { $0.changingSpeaker(of: line.id, toPerson: name) }
    }
    func rename(_ speaker: Speaker, to name: String, force: Bool = false) {
        guard name != speaker.name else { return }
        if !force, let known = meeting?.speaker(named: name), known.id != speaker.id {
            Task { try? await Task.sleep(for: .milliseconds(400)); twins = (speaker, known) }     // the first dialog has to close
        } else {
            edit { try await $0.rename(speaker.id, to: name, in: $1) }
            update { $0.renamingInSummary(speaker, to: name) }
        }
    }
    func join(_ twins: (voice: Speaker, known: Speaker)) {
        let voice = twins.voice.id, known = twins.known.id
        notesAreOld = true
        update { $0.joining(voice, into: known) }
    }

    // MARK: Misheard words

    func accept(_ fix: WordFix) {
        WordMemory.accept(fix)
        checking?.cancel()       // it starts again when the lines change
        doubts.removeAll { $0.heard == fix.heard }
        edit { engine, id in
            // From the engine, not from the screen: a second quick Accept on the same line has to keep the first.
            let lines = try await engine.list().first { $0.id == id }?.lines ?? []
            for line in lines where fix.lines.contains(line.id) { try await engine.edit(line.id, text: fix.text(in: line), in: id) }
            try await engine.update(id) { $0.correctingNotes(fix) }
        }
    }
    func reject(_ fix: WordFix) {
        WordMemory.reject(fix)
        doubts.removeAll { $0.id == fix.id }
    }
    /// The user typed what an unknown name should be.
    func correct(_ heard: String, to right: String) {
        guard let meeting else { return }
        WordMemory.learn(right)
        accept(WordFix(heard, to: right, in: meeting.lines))
    }

    /// Behind the scenes: an hour of talk takes a few seconds.
    private func findDoubts() {
        checking?.cancel()
        checking = Task {
            try? await Task.sleep(for: .milliseconds(400))      // changes come in bursts
            guard !Task.isCancelled, let now = meeting, now.stage == .done, now.summary != "" else { return }    // a word accepted while the notes are written would not reach them
            let known = Array(WordMemory.names.union(names)), accepted = WordMemory.accepted, rejected = WordMemory.rejected
            var found = await Task.detached(priority: .utility) { now.wordFixes(names: known, accepted: accepted, rejected: rejected) }.value
            let fine = Set((known + now.speakers.map(\.name)).flatMap { $0.lowercased().split(separator: " ").map(String.init) })
            var seen = Set(found.map { $0.heard.lowercased() }), asked: [WordFix] = []
            for line in now.lines {
                if Task.isCancelled { return }
                for doubt in AppleWords.doubts(in: line.text) where !fine.contains(doubt.word.lowercased()) && seen.insert(doubt.word.lowercased()).inserted {
                    let fix = WordFix(doubt.word, to: doubt.right ?? "", in: now.lines)
                    if rejected.contains(fix.id) || fix.lines.isEmpty { continue }
                    if fix.isAsked { asked.append(fix) } else { found.append(fix) }
                }
                await Task.yield()
            }
            if !Task.isCancelled, meeting?.id == now.id { doubts = (found + asked).filter { !WordMemory.rejected.contains($0.id) } }
        }
    }

    // MARK: Changing text in place

    func edit(_ what: Editing.What, _ text: String) {
        finishEditing()
        editing = Editing(what: what, before: text, text: text)
    }

    func type(_ text: String) {
        editing?.text = text.replacingOccurrences(of: "\n", with: " ")
        if text.contains("\n") { finishEditing() }       // the keyboard's Done key
    }

    func finishEditing() {
        guard let done = editing else { return }
        editing = nil
        let text = done.text.trimmed
        guard text != done.before else { return }
        switch done.what {
        case .title: update { _ in [.title(text ?? "")] }
        case .summary: update { _ in [.summary(text)] }
        case .line(let line):
            guard let text else { return }
            notesAreOld = true
            edit { try await $0.edit(line.id, text: text, in: $1) }
        case .note(let item):
            guard let text else { return remove(item) }     // nothing left of it
            update { $0.changingTitle(of: item.id, to: text) }
        }
    }

    func remove(_ item: NoteItem) {
        editing = nil
        removed = item
        update { $0.removing(item.id) }
        Task { try? await Task.sleep(for: .seconds(6)); if removed?.id == item.id { removed = nil } }
    }

    func undoRemove() {
        guard let item = removed else { return }
        removed = nil
        update { $0.restoring(item.id) }
    }

    func makeTodo(from line: TranscriptLine) {
        finishEditing()
        let id = NoteItem.ID()
        edit {
            try await $0.update($1) { $0.addingTodo(id, from: line.id) }
            Task { await self.openTodo(id) }
        }
    }

    /// Opens the new to-do for editing: the spoken line is rarely a good title.
    private func openTodo(_ id: NoteItem.ID) async {
        tab = .todos
        for _ in 0..<20 {
            if let item = meeting?.notes.first(where: { $0.id == id }) { return edit(.note(item), item.title) }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    // MARK: Listening

    func play(from time: TimeInterval) {
        guard let meeting else { return }
        Task { if await !player.play(meeting, from: time) { problem = "That part of the recording couldn’t be played." } }
    }

    func dropDots() { Task { if await !player.drop() { problem = "That part of the recording couldn’t be played." } } }

    private func update(_ change: @escaping @Sendable (Meeting) -> [MeetingEvent]) { edit { try await $0.update($1, change) } }

    private func edit(_ change: @escaping @Sendable (any MeetingEngine, MeetingID) async throws -> Void) {
        guard let id = meeting?.id else { return }
        saving = Task { [engine, saving] in
            await saving?.value       // in the order they were made: a to-do made right after fixing a line needs the fixed words
            do { try await change(engine, id) } catch { problem = "That change couldn’t be saved." }
        }
    }

    // MARK: Events

    private func show(_ next: Meeting) {
        following?.cancel()
        isStopping = false
        meeting = next
        failed = nil
        isReading = false
        notesAreOld = false
        removed = nil
        doubts = []
        stopWriting()
        areNotesReady = false
        tab = .summary
        following = Task {
            for await event in await engine.events(next.id) {
                if Task.isCancelled { return }
                handle(event)
            }
        }
    }

    private func handle(_ event: MeetingEvent) {
        switch event {
        case .level(let level): pulse.hear(level)
        case .voice(let voice, let late): pulse.hear(voice: voice, late: late)
        case .speakers(let all) where !all.isEmpty: pulse.count(all.count)
        case .failed(let stage, _): failed = stage
        case .writing(let step): nextStep = step; showStep()
        case .summary("") where writingSince == nil: 
            (writingSince, writing) = (.now, nil)
            dots.said = (meeting?.lines ?? []).map { ($0.text.split(separator: " ").count, $0.speaker ?? 0) }
        case .summary(let text) where text != "" && writingSince != nil:
            let reads = isReading && (tab == .transcript || tab == .timeline)
            stopWriting()
            areNotesReady = reads
            if text != nil, tab == .summary, !UIAccessibility.isReduceMotionEnabled { land() }
            AccessibilityNotification.Announcement("Your notes are ready").post()
        case .stage:
            if failed != nil { tab = .summary }
            failed = nil
            isReading = false
        default: break
        }
        meeting?.apply(event)
        switch event {
        case .summary(""): doubts = []
        case .stage(.done), .summary: findDoubts()
        case .line where meeting?.stage == .done: findDoubts()
        default: break
        }
    }

    /// Each step stays long enough to read. One that is already over by then is skipped.
    private func showStep() {
        guard reading == nil, let step = nextStep, step != writing else { return }
        writing = step
        reading = Task {
            try? await Task.sleep(for: .seconds(1.1))
            if Task.isCancelled { return }
            reading = nil
            showStep()
        }
    }

    private func stopWriting() {
        reading?.cancel()
        (reading, nextStep, writingSince) = (nil, nil, nil)
        guard landing != nil else { return }
        landing = nil
        dots.arrived()
    }

    /// The dots fly to where the summary appears.
    private func land() {
        let now = Date.now
        dots.takeOff()
        landing = now
        Task {
            try? await Task.sleep(for: .seconds(Writing.time))
            if landing == now { landing = nil; dots.arrived() }
        }
    }
}
