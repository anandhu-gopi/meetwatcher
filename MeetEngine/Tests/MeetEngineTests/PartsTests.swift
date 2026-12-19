import Foundation
import MeetCore
import MeetEngine
import Testing

// Everything here uses only what another package can see, as somebody who brings their own models would.
extension LocalEngine {
    init(speech: any SpeechModel, english: (any SpeechModel)? = nil, speakers: any SpeakerModel, writer: (any NotesModel)? = nil, source: any AudioSource, folder: URL) {
        self.init(Parts(listening: source, hindiAndEnglish: speech, english: english, speakers: speakers, notes: writer), folder: folder)
    }
}

private struct TenSeconds: AudioSource {
    func start(into file: URL, level: @escaping @Sendable (Float) -> Void) async throws { try Data(count: 10 * 32000).write(to: file) }
    func stop() async {}
}
private struct MySpeech: SpeechModel {
    let text: String
    func load() async throws {}
    func begin() async throws {}
    func hear(_ samples: [Float]) async throws -> [Word] { try await end() }
    func end() async throws -> [Word] {
        text.split(separator: " ").enumerated().map { n, t in Word(text: String(t), start: Double(n) * 0.4, end: Double(n) * 0.4 + 0.3) }
    }
}
private struct MySpeakers: SpeakerModel {
    func load() async throws {}
    func begin() async throws {}
    func hear(_ samples: [Float]) async throws -> Voices { try await end() }
    func end() async throws -> Voices {
        Voices(likely: Data((0..<125).flatMap { _ in [250, 0, 0, 0, 0, 0, 0, 0] }), loud: Data(repeating: 80, count: 125))
    }
}
private struct MyNotes: NotesModel {
    func notes(of meeting: Meeting, names: [String], doing: @escaping @Sendable (WritingStep) -> Void) async throws -> ModelNotes {
        ModelNotes(tasks: [.init(task: "Prepare the demo", who: "Akash", when: nil, line: 1)], summary: "Akash will prepare the demo.")
    }
}

@Test func otherModelsFitIn() async throws {
    let parts = Parts(listening: TenSeconds(), hindiAndEnglish: MySpeech(text: "कल demo है"), english: MySpeech(text: "Akash will prepare the demo."), speakers: MySpeakers(), notes: MyNotes())
    let e = LocalEngine(parts, folder: FileManager.default.temporaryDirectory.appending(path: "parts-\(UUID())"))
    let id = try await e.start(title: "", names: ["Akash"], language: .english)
    await e.stop()
    for await event in await e.events(id) { if case .summary(let s?) = event, !s.isEmpty { break } }
    let m = try await e.list()[0]
    #expect(m.lines.map(\.text) == ["Akash will prepare the demo."] && m.speakers.count == 1)
    #expect(m.summary == "Akash will prepare the demo." && m.items(.action).map(\.text) == ["Prepare the demo"])
}
