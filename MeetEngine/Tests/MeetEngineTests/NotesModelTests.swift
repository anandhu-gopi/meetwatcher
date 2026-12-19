import Foundation
import MeetCore
@testable import MeetEngine
import Testing

private actor OneLine: SpeechModel {
    func load() {}
    func begin() {}
    func hear(_ samples: [Float]) -> [Word] { words }
    func end() -> [Word] { words }
    private var words: [Word] { "landing page मैं बना दूंगा friday तक".split(separator: " ").enumerated().map { Word(text: String($1), start: Double($0) * 0.25, end: Double($0) * 0.25 + 0.2) } }
}
private actor OneVoice: SpeakerModel {
    func load() {}
    func begin() {}
    func hear(_ samples: [Float]) -> Voices { end() }
    func end() -> Voices { Voices(likely: Data((0..<50).flatMap { _ in (0..<Voices.count).map { $0 == 0 ? 250 : 0 } }), loud: Data(repeating: 80, count: 50)) }
}
private struct Quiet: AudioSource {
    func start(into file: URL, level: @escaping @Sendable (Float) -> Void) async throws { try Data(count: 4 * 32000).write(to: file) }
    func stop() async {}
}
/// Answers when told to.
private actor Scripted: NotesModel {
    var asked = 0, stopped = 0, open: Bool
    let fails: Bool
    init(open: Bool = true, fails: Bool = false) { self.open = open; self.fails = fails }
    func answer() { open = true }
    func notes(of meeting: Meeting, names: [String], doing: @escaping @Sendable (WritingStep) -> Void) async throws -> ModelNotes {
        asked += 1
        doing(.todos)
        do { while !open { try await Task.sleep(for: .milliseconds(10)) } } catch { stopped += 1; throw error }
        if fails { throw CocoaError(.featureUnsupported) }
        return ModelNotes(tasks: [.init(task: "Make the landing page", who: "Speaker 1", when: "Friday", line: 1)], summary: "Speaker 1 will make the landing page by Friday.")
    }
}

private func folder() -> URL { FileManager.default.temporaryDirectory.appending(path: "notes-\(UUID())") }
private func engine(_ writer: Scripted, _ folder: URL = folder()) -> LocalEngine { LocalEngine(speech: OneLine(), speakers: OneVoice(), writer: writer, source: Quiet(), folder: folder) }
private func wait(_ e: LocalEngine, _ id: MeetingID, until ready: (Meeting) -> Bool) async throws -> Meeting {
    for _ in 0..<500 {
        if let m = try await e.list().first(where: { $0.id == id }), ready(m) { return m }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("never ready")
    return try await e.list().first { $0.id == id }!
}

@Test func gemmaBringsToDosAndSummaryTogether() async throws {
    let gemma = Scripted(open: false), e = engine(gemma), id = try await e.start(title: "", names: [])
    await e.stop()
    let reading = try await wait(e, id) { $0.stage == .done && $0.summary == "" }
    #expect(reading.items.isEmpty && !reading.lines.isEmpty)        // the transcript is there already
    await gemma.answer()
    let m = try await wait(e, id) { $0.summary != "" }
    #expect(m.items.map(\.text) == ["Make the landing page"] && m.items[0].owner == .speaker(0))
    #expect(m.summary == "Speaker 1 will make the landing page by Friday.")
}

@Test func theScreenHearsWhatGemmaIsDoing() async throws {
    let gemma = Scripted(open: false), e = engine(gemma), id = try await e.start(title: "", names: [])
    let events = await e.events(id)
    await e.stop()
    for await event in events { if case .writing(let step) = event { #expect(step == .todos); break } }
    await gemma.answer()
    _ = try await wait(e, id) { $0.summary?.isEmpty == false }
}

@Test func whenGemmaFailsTheRulesFindTheToDo() async throws {
    let e = engine(Scripted(fails: true)), id = try await e.start(title: "", names: [])
    await e.stop()
    let m = try await wait(e, id) { $0.stage == .done && $0.summary == nil && !$0.items.isEmpty }
    #expect(m.items.map(\.kind) == [.action])
}

@Test func aNewRecordingStopsGemmaAndItReadsAgainLater() async throws {
    let gemma = Scripted(open: false), e = engine(gemma), first = try await e.start(title: "", names: [])
    await e.stop()
    _ = try await wait(e, first) { $0.summary == "" && $0.stage == .done }
    while await gemma.asked == 0 { try await Task.sleep(for: .milliseconds(5)) }
    let second = try await e.start(title: "", names: [])
    while await gemma.stopped == 0 { try await Task.sleep(for: .milliseconds(5)) }
    #expect(await gemma.asked == 1)         // nothing runs beside the recording
    await gemma.answer()
    await e.stop()
    let a = try await wait(e, first) { $0.summary?.isEmpty == false }, b = try await wait(e, second) { $0.summary?.isEmpty == false }
    #expect(a.items.count == 1 && b.items.count == 1)
}

@Test func aMeetingClosedWhileGemmaReadsCanBeFinished() async throws {
    let dir = folder(), id: MeetingID
    do {
        let e = engine(Scripted(open: false), dir)
        id = try await e.start(title: "", names: [])
        await e.stop()
        _ = try await wait(e, id) { $0.stage == .done && $0.summary == "" }
        try await Task.sleep(for: .milliseconds(50))
    }
    let e = engine(Scripted(), dir)
    #expect(try await e.list()[0].stage == .writingNotes)       // the screen offers Try again
    await e.retry(id)
    #expect(try await wait(e, id) { $0.summary?.isEmpty == false }.items.count == 1)
}

@Test func deletingAMeetingStopsGemma() async throws {
    let gemma = Scripted(open: false), e = engine(gemma), id = try await e.start(title: "", names: [])
    await e.stop()
    while await gemma.asked == 0 { try await Task.sleep(for: .milliseconds(5)) }
    try await e.delete(id)
    #expect(await gemma.stopped == 1)
    #expect(try await e.list().isEmpty)
}

/// The second recording cannot start.
private actor OnceOnly: AudioSource {
    var used = false
    func start(into file: URL, level: @escaping @Sendable (Float) -> Void) async throws {
        if used { throw CocoaError(.featureUnsupported) }
        used = true
        try Data(count: 4 * 32000).write(to: file)
    }
    func stop() async {}
}
@Test func aRecordingThatCannotStartDoesNotStopTheNotesForGood() async throws {
    let gemma = Scripted(open: false), e = LocalEngine(speech: OneLine(), speakers: OneVoice(), writer: gemma, source: OnceOnly(), folder: folder())
    let id = try await e.start(title: "", names: [])
    await e.stop()
    _ = try await wait(e, id) { $0.summary == "" }
    while await gemma.asked == 0 { try await Task.sleep(for: .milliseconds(10)) }
    await #expect(throws: CocoaError.self) { _ = try await e.start(title: "", names: []) }
    await gemma.answer()
    #expect(try await wait(e, id) { $0.summary?.isEmpty == false }.items(.action).count == 1)
}
