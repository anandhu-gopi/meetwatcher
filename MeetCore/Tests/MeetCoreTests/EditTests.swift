import Foundation
import Testing
@testable import MeetCore

private let names = ["Priya", "Rahul", "Neha"]

private func sample() -> Meeting {
    func line(_ start: Double, _ who: Int?, _ text: String) -> TranscriptLine { TranscriptLine(id: UUID(), start: start, end: start + 2, speaker: who, text: text, isFinal: true) }
    let lines = [line(0, 0, "plan final करना है"), line(5, 1, "landing page मैं बना दूंगा"), line(9, 2, "app testing राहुल तुम कर लोगे")]
    func task(_ l: TranscriptLine, _ owner: Owner) -> NoteItem { NoteItem(id: UUID(), kind: .action, about: l.text, text: l.text, owner: owner, due: nil, quote: l.text, line: l.id, time: l.start) }
    return Meeting(id: UUID(), title: "", startedAt: .now, speakers: names.enumerated().map { Speaker(id: $0, name: $1, isWearer: $0 == 2) },
                   lines: lines, items: [task(lines[1], .speaker(1)), task(lines[2], .speaker(1))], stage: .done)
}
private func after(_ m: Meeting, _ events: [MeetingEvent]) -> Meeting { var m = m; events.forEach { m.apply($0) }; return m }

@Test func changingWhoSpokeMovesTheirOwnTask() {
    let m = sample()
    let own = after(m, m.changingSpeaker(of: m.lines[1].id, to: 0))
    #expect(own.lines[1].speaker == 0 && own.lines[1].speakerSetByUser)
    #expect(own.items[0].owner == .speaker(0), "“I will make it” now belongs to Priya")
    let asked = after(m, m.changingSpeaker(of: m.lines[2].id, to: 0))
    #expect(asked.items[1].owner == .speaker(1), "Rahul was asked, whoever asked him")

    var chosen = m
    chosen.items[0].ownerSetByUser = true
    #expect(after(chosen, chosen.changingSpeaker(of: m.lines[1].id, to: 0)).items[0].owner == .speaker(1), "the user’s own choice stays")
    #expect(m.changingSpeaker(of: m.lines[1].id, to: 1).isEmpty)
}

@Test func aLineCanGoToSomeoneNew() {
    let m = sample()
    let new = after(m, m.changingSpeaker(of: m.lines[0].id, toPerson: "Vikram"))
    #expect(new.speakers.map(\.name) == names + ["Vikram"] && new.lines[0].speaker == 3)
    let known = after(m, m.changingSpeaker(of: m.lines[0].id, toPerson: "rahul"))
    #expect(known.speakers.count == 3 && known.lines[0].speaker == 1, "a name that is already there is the same person")
}

@Test func twoVoicesCanBeOnePerson() {
    let m = sample()
    let one = after(m, m.joining(2, into: 1))
    #expect(one.speakers.map(\.id) == [0, 1] && one.speakers[1].isWearer)
    #expect(one.lines.map(\.speaker) == [0, 1, 1])
}

@Test func chosenSpeakersSurviveRelabelling() {
    var m = sample()
    m = after(m, m.changingSpeaker(of: m.lines[0].id, toPerson: "Vikram"))
    var heard = m.lines
    for i in heard.indices { heard[i].speaker = i % 2; heard[i].speakerSetByUser = false }
    let new = m.keepingChosenSpeakers(in: heard, Array(m.speakers.prefix(2)))
    #expect(new.speakers.map(\.name) == ["Priya", "Rahul", "Vikram"])
    #expect(new.lines.map(\.speaker) == [2, 1, 0])
}

@Test func editsStayThroughTitlesAndARewrite() async throws {
    let engine = FakeEngine(speed: 50)
    let id = try await engine.start(title: "", names: [])
    await engine.stop()
    func until(_ stop: (Meeting) -> Bool) async -> Meeting {
        var m = Meeting(id: id, title: "", startedAt: .now)
        for await e in await engine.events(id) { m.apply(e); if stop(m) { break } }
        return m
    }
    func settled(_ m: Meeting) -> Bool { m.stage == .done && m.items.last { $0.kind == .action }?.text == "Test the app" }

    let m = await until { $0.stage == .done }
    let page = try #require(m.items.first { $0.about == "landing page" }), legal = try #require(m.items.first { $0.about == "vendor legal team" }), todo = UUID()
    try await engine.update(id) { $0.changingTitle(of: page.id, to: "New website") }
    try await engine.update(id) { $0.removing(legal.id) }
    try await engine.update(id) { $0.addingTodo(todo, from: $0.lines[18].id) }
    try await engine.update(id) { $0.changingSpeaker(of: $0.lines[0].id, toPerson: "Vikram") }
    try await engine.update(id) { _ in [.title("Holi launch")] }
    try await engine.edit(m.lines[3].id, text: "नई बात", in: id)

    func check(_ m: Meeting) {
        #expect(m.notes.first { $0.id == page.id }?.title == "New website")
        #expect(!m.notes.contains { $0.id == legal.id } && !m.markdown().contains("legal team is slow"))
        #expect(m.items(.action).contains { $0.id == todo && $0.quote == m.lines[18].text })
        #expect(m.lines[0].speaker == 3 && m.lines[3].text == "नई बात" && m.heading == "Holi launch")
    }
    check(await until(settled))
    await engine.rewriteNotes(id)
    _ = await until { $0.stage != .done }      // it really started again
    check(await until(settled))
    try await engine.relabel(people: 3, in: id)
    _ = await until { $0.stage != .done }      // it really started again
    check(await until(settled))
    try await engine.update(id) { $0.restoring(legal.id) }
    #expect(await until(settled).notes.contains { $0.id == legal.id })
}

@Test func notesFollowCorrectedSpeakers() async throws {
    let engine = FakeEngine(speed: 50)
    let id = try await engine.start(title: "", names: [])
    await engine.stop()
    func until(_ stop: (Meeting) -> Bool) async -> Meeting {
        var m = Meeting(id: id, title: "", startedAt: .now)
        for await e in await engine.events(id) { m.apply(e); if stop(m) { break } }
        return m
    }
    _ = await until { $0.stage == .done }
    try await engine.update(id) { $0.joining(2, into: 0) }      // Neha was Priya all along
    await engine.rewriteNotes(id)
    _ = await until { $0.stage != .done }
    let m = await until { $0.stage == .done }
    #expect(m.items(.action).map { m.name(of: $0.owner) } == ["Rahul", "Priya", "Open", "Priya"])
}

@Test func namingAVoiceAlsoNamesItInTheSummary() {
    var m = Meeting(id: UUID(), title: "", startedAt: .now, speakers: [Speaker(id: 0, name: "Speaker 1", isWearer: true), Speaker(id: 1, name: "Neha", isWearer: false)])
    m.summary = "Speaker 1 makes the deck. Neha helps."
    m.renamingInSummary(m.speakers[0], to: "Priya").forEach { m.apply($0) }
    #expect(m.summary == "Priya makes the deck. Neha helps.")
    #expect(m.renamingInSummary(m.speakers[1], to: "Nisha").isEmpty)
}

@Test func theSampleSummaryPassesItsOwnChecks() async throws {
    let engine = FakeEngine(speed: 500)
    let id = try await engine.start(title: "", names: [])
    await engine.stop()
    var m = Meeting(id: id, title: "", startedAt: .now)
    for await event in await engine.events(id) { m.apply(event); if m.summary == FakeEngine.summary { break } }
    #expect(SummaryChecker.keep(FakeEngine.summary, of: m, names: FakeEngine.names) == FakeEngine.summary)
}

@Test func acceptingAWordAlsoCorrectsTheNotes() {
    var m = Meeting(id: UUID(), title: "", startedAt: .now)
    m.lines = ["Dakach will test the app", "Thanks Dakach.", "Kash is here"].enumerated().map { TranscriptLine(id: UUID(), start: Double($0), end: Double($0) + 1, speaker: nil, text: $1, isFinal: true) }
    m.items = [NoteItem(id: UUID(), kind: .action, about: "app", text: "Test the app with Dakach", owner: .person("Dakach"), due: nil, quote: "Dakach will test the app", line: m.lines[0].id, time: 0)]
    m.items[0].changedFrom = "Dakach tests on Friday"
    m.summary = "Dakach is testing the app."
    let fix = WordFix("Dakach", to: "Dakshi", in: m.lines)
    #expect(fix.lines == [m.lines[0].id, m.lines[1].id])
    #expect(fix.text(in: m.lines[1]) == "Thanks Dakshi.")
    m.correctingNotes(fix).forEach { m.apply($0) }
    #expect(m.items[0].text == "Test the app with Dakshi" && m.items[0].quote == "Dakshi will test the app" && m.items[0].owner == .person("Dakshi") && m.items[0].changedFrom == "Dakshi tests on Friday")
    #expect(m.summary == "Dakshi is testing the app.")
    #expect(m.correctingNotes(fix).isEmpty)
}
