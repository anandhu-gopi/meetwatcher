import Foundation
import Testing
@testable import MeetCore

/// Runs the fake the way the screens do: only through events.
private func play(_ engine: FakeEngine, _ id: MeetingID, until stop: (MeetingEvent) -> Bool) async -> Meeting {
    var m = Meeting(id: id, title: "", startedAt: .now)
    for await e in await engine.events(id) { m.apply(e); if stop(e) { break } }
    return m
}
private func isDone(_ e: MeetingEvent) -> Bool { if case .stage(.done) = e { true } else { false } }
/// The last short title has arrived.
private func tidied(_ engine: FakeEngine, _ id: MeetingID) async -> Meeting {
    var m = Meeting(id: id, title: "", startedAt: .now)
    for await e in await engine.events(id) {
        m.apply(e)
        if m.stage == .done, m.items(.action).last?.text == "Test the app" { break }
    }
    return m
}
private func isFailed(_ e: MeetingEvent) -> Bool { if case .failed = e { true } else { false } }

@Test func notesMatchTheAnswerKey() async throws {
    let engine = FakeEngine(speed: 500)
    let id = try await engine.start(title: "", names: ["Rahul", "Neha"])
    await engine.stop()
    let m = await tidied(engine, id)

    #expect(m.lines.count == 33)
    #expect(m.lines.allSatisfy { $0.isFinal && $0.speaker != nil })
    #expect(m.items(.decision).map(\.text) == ["Ads budget is ₹2,50,000", "500 beta users for testing", "Launch on 22 March"])
    #expect(m.items(.action).map { m.name(of: $0.owner) } == ["Rahul", "Neha", "Open", "Priya"])
    #expect(m.items(.dropped).map(\.text) == ["Referral program"])
    #expect(m.heading == "Launch on 22 March")
    #expect(m.items.allSatisfy { i in m.lines.first { $0.id == i.line }!.text.contains(i.quote) }, "every quote is verbatim")
    #expect(!m.speakers.contains { $0.name == "Vikram" })
}

@Test func liveTextIsCorrectedInPlace() async throws {
    let engine = FakeEngine(speed: 200)
    let id = try await engine.start(title: "", names: [])
    var versions: [String] = []
    for await e in await engine.events(id) {
        if case .line(let l) = e, l.start == 30 { versions.append(l.text); if l.isFinal { break } }
    }
    #expect(versions.contains("done तो launch पंद्रह मौज को होगा"))
    #expect(versions.last == "done तो launch पंद्रह march को होगा")
}

@Test func failureKeepsTheTranscriptAndRetryFinishes() async throws {
    let engine = FakeEngine(speed: 500, failures: 1)
    let id = try await engine.start(title: "", names: [])
    await engine.stop()
    let stuck = await play(engine, id, until: isFailed)
    #expect(stuck.lines.count == 33 && stuck.items.isEmpty)
    #expect(await play(engine, id, until: isFailed).stage == .writingNotes, "reopening says it failed, instead of waiting forever")
    await engine.retry(id)
    #expect(await play(engine, id, until: isDone).items.count == 10)
}

@Test func editsReachEveryView() async throws {
    let engine = FakeEngine(speed: 500)
    let id = try await engine.start(title: "", names: [])
    await engine.stop()
    let m = await play(engine, id, until: isDone)
    let open = try #require(m.items(.action).first { $0.owner == .open })
    try await engine.setOwner(open.id, .speaker(2), in: id)
    try await engine.setDone(open.id, true, in: id)
    try await engine.rename(2, to: "Meera", in: id)
    _ = await tidied(engine, id)
    let text = try await engine.markdown(id)
    #expect(text.contains("- [x] Make a customer feedback deck for investors · Meera · no date"))
    #expect(text.contains("Launch on 22 March (changed from 15 March)"))

    try await engine.relabel(people: 4, in: id)
    let four = await play(engine, id, until: isDone)
    #expect(four.speakers.map(\.name) == ["Priya", "Rahul", "Meera", "Speaker 4"])
    #expect(try await engine.audio(id, from: 10, to: 12).count == 64000)
}

@Test func userEditsSurviveARewrite() async throws {
    let engine = FakeEngine(speed: 500)
    let id = try await engine.start(title: "", names: [])
    await engine.stop()
    let m = await play(engine, id, until: isDone)
    let deck = try #require(m.items.first { $0.about == "feedback deck" }), users = try #require(m.items.first { $0.about == "beta users" })
    let day = Date(timeIntervalSince1970: 1_798_000_000)
    try await engine.setOwner(deck.id, .speaker(2), in: id)
    try await engine.setDone(deck.id, true, in: id)
    try await engine.setDue(deck.id, day, in: id)
    try await engine.confirm(item: users.id, in: id)

    try await engine.relabel(people: 2, in: id)   // Neha's voice disappears
    let after = await play(engine, id, until: isDone)
    let kept = try #require(after.items.first { $0.about == "feedback deck" })
    #expect(kept.owner == .person("Neha") && kept.needsCheck)
    #expect(kept.isDone && kept.due?.date == day)
    #expect(after.items.first { $0.about == "beta users" }?.needsCheck == false)
    #expect(after.lines.allSatisfy { $0.doubtful.isEmpty })
}

@Test func screensGetDigitsAndChecksGetTheRawWords() async throws {
    let engine = FakeEngine(speed: 500)
    let id = try await engine.start(title: "", names: [])
    await engine.stop()
    let line = try #require(await play(engine, id, until: isDone).lines.first { $0.start == 30 })
    #expect(line.text == "done तो launch पंद्रह march को होगा")
    #expect(line.display == "done तो launch 15 March को होगा")
}

@Test func shortLabelsReadAsTitles() {
    func item(_ text: String, _ kind: NoteItem.Kind = .decision, check: Bool = false) -> NoteItem {
        NoteItem(id: UUID(), kind: kind, about: "", text: text, owner: .open, due: nil, quote: "", line: UUID(), time: 0, needsCheck: check)
    }
    #expect(item("feedback deck").title == "Feedback deck")
    #expect(item("iPhone demo").title == "iPhone demo")
    #expect(item("₹2,50,000 for ads").title == "₹2,50,000 for ads")

    var m = Meeting(id: UUID(), title: "", startedAt: .now, items: [item("launch date", check: true), item("ads budget"), item("hire an intern", .question, check: true)], stage: .done)
    #expect(m.heading == "Ads budget", "an unsure decision is never the headline")
    #expect(m.markdown().contains("- Hire an intern **Check**"))
    m.stage = .checkingNotes
    #expect(m.heading.hasPrefix("Meeting on ") && m.notes.isEmpty && !m.markdown().contains("intern"), "unchecked notes are never shown")
    m.stage = .done
    m.items.remove(at: 1)
    #expect(m.heading.hasPrefix("Meeting on "))
}

@Test func notesAppearInTheirWordsThenGetShortTitles() async throws {
    let engine = FakeEngine(speed: 50)
    let id = try await engine.start(title: "", names: [])
    await engine.stop()
    let first = await play(engine, id, until: isDone)
    let names = first.speakers.map(\.name), deck = try #require(first.items.first { $0.about == "feedback deck" })
    #expect(deck.text == "customer feedback का एक deck भी चाहिए investors के लिए कोई बना देगा")
    #expect(first.notes.allSatisfy { $0.isOwnWords(names: names) })
    #expect(first.heading.hasPrefix("Meeting on "), "a long spoken sentence is not used as the title")
    try await engine.setOwner(deck.id, .speaker(1), in: id)      // before its short title arrives

    let later = await tidied(engine, id)
    #expect(later.items.map(\.id) == first.items.map(\.id))
    #expect(later.notes.allSatisfy { !$0.isOwnWords(names: names) })
    let kept = try #require(later.items.first { $0.id == deck.id })
    #expect(kept.text == "Make a customer feedback deck for investors" && kept.owner == .speaker(1) && kept.ownerSetByUser)
}

@Test func eachNewVoiceIsToldWhileRecording() async throws {
    let engine = FakeEngine(speed: 50)
    let id = try await engine.start(title: "", names: [])
    var order: [SpeakerID] = []
    for await event in await engine.events(id) {
        guard case .voice(let voice, let late) = event else { continue }
        #expect(late < 2.5)
        if !order.contains(voice) { order.append(voice) }
        if order.count == 3 { break }
    }
    #expect(order == [0, 1, 2], "numbered as they are first heard")
}

@Test func warmUpReturnsOnlyWhenReady() async throws {
    let began = ContinuousClock.now
    try await FakeEngine(loading: 0.2).warmUp()
    #expect(ContinuousClock.now - began >= .milliseconds(200))
}

/// As with Gemma: the transcript is ready first, then to-dos, decisions and summary come together.
@Test func aNotesModelSaysWhatItIsDoingAndBringsEverythingAtOnce() async throws {
    let engine = FakeEngine(speed: 50, thinking: 5)
    let id = try await engine.start(title: "", names: [])
    var seen = Meeting(id: id, title: "", startedAt: .now), steps: [WritingStep] = [], itemsWhileWriting = 0
    let events = await engine.events(id)
    await engine.stop()
    for await event in events {
        seen.apply(event)
        if case .writing(let step) = event { steps.append(step); itemsWhileWriting += seen.items.count; #expect(seen.stage == .done && seen.summary == "") }
        if seen.stage == .done, seen.summary?.isEmpty == false { break }
    }
    #expect(steps == WritingStep.allCases)
    #expect(itemsWhileWriting == 0)
    #expect(seen.items(.action).contains { $0.title == "Build the landing page" } && seen.items(.decision).count == 3)
}
