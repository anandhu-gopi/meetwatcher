import Foundation
import Testing
@testable import MeetCore

private let ist = TimeZone(identifier: "Asia/Kolkata")!
private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
    var c = Calendar(identifier: .gregorian); c.timeZone = ist
    return c.date(from: DateComponents(year: y, month: m, day: d))!
}
private let monday = day(2026, 12, 21)
private let names = ["Priya", "Rahul", "Neha"]

// MARK: Numbers, days, names

@Test(arguments: [
    ("पंद्रह march", 15.0), ("March 15th", 15), ("launch बाईस march", 22), ("twenty second of March", 22), ("the fifteenth of March", 15),
    ("दो लाख पचास हज़ार", 250_000), ("2.5 lakh", 250_000), ("₹2,50,000", 250_000), ("two lakh fifty thousand", 250_000), ("ढाई लाख", 250_000), ("250k", 250_000),
    ("फाइव हंड्रेड यूज़र्स", 500), ("फिफ्टीन्थ मार्च", 15), ("टू लाख फिफ्टी थाउज़ेंड", 250_000), ("ट्वेंटी सेकंड मार्च", 22), ("वन पॉइंट सेवन मिलियन", 1_700_000),
    ("पाँच सौ users", 500), ("five hundred", 500), ("साढ़े तीन लाख", 350_000), ("एक सौ बीस रुपये", 120),
])
func numbersHaveOneForm(_ text: String, _ value: Double) {
    let n = Normalizer.facts(text, liberal: false).compactMap { if case .number(let x) = $0 { x } else { nil } }
    #expect(n == [value])
}

@Test func smallWordsAreNotNumbersOnTheirOwn() {
    #expect(Normalizer.facts("कर दो", liberal: false).isEmpty)
    #expect(Normalizer.facts("एक idea है", liberal: false).isEmpty)
    #expect(Normalizer.facts("what do we do", liberal: false).isEmpty)
    #expect(Normalizer.facts("you may go", liberal: false).isEmpty)
    #expect(Normalizer.facts("let's do March 22nd", liberal: false) == [.number(22), .month(3)])
    #expect(Normalizer.facts("do March ko", liberal: false) == [.number(2), .month(3)])
    #expect(Normalizer.facts("launch के साथ", liberal: true).isEmpty)
}

@Test func daysMatchAcrossLanguages() {
    for w in ["शुक्रवार", "shukravaar", "shukrawar", "Friday", "फ्राइडे"] { #expect(Normalizer.facts(w, liberal: false) == [.weekday(6)], "\(w)") }
    #expect(Normalizer.facts("वेन्ज़डे तक", liberal: false) == [.weekday(4)])
    #expect(Normalizer.facts("वन थर्टी फाइव", liberal: true).contains(.number(135)))
    #expect(Normalizer.facts("kal tak", liberal: false) == Normalizer.facts("by tomorrow", liberal: false))
}

@Test func namesMatchAcrossScripts() {
    let typed = names + ["Vikram", "Karan", "Anandhu", "Deepak"]
    for (heard, name) in [("नेहा", "Neha"), ("बिक्रम", "Vikram"), ("राहुल", "Rahul"), ("प्रिया", "Priya"), ("आनंदु", "Anandhu"), ("दीपक", "Deepak"), ("करण", "Karan")] {
        #expect(NameMatcher.match(heard, in: typed) == name, "\(heard)")
    }
    for word in ["निहार", "रहा", "नहीं", "कारण", "मैं", "क्या", "है", "करना", "करें", "कहां"] { #expect(NameMatcher.match(word, in: typed) == nil, "\(word)") }
    for word in ["मोहन", "सही", "दिया", "करती", "सकते", "समय", "part"] {
        #expect(NameMatcher.match(word, in: ["Rohan", "Sahil", "Divya", "Bharti", "Shakti", "Samay", "Parth"]) == nil, "\(word)")
    }
    #expect(NameMatcher.match("नेहा", in: ["Sneha", "Neha"]) == "Neha")
}

@Test func displayUsesDigitsOnlyWhenSure() {
    #expect(NameFixer.display("done तो launch पंद्रह march को होगा", names: names) == "done तो launch 15 March को होगा")
    #expect(NameFixer.display("okay ads budget दो लाख पचास हज़ार final", names: names) == "okay ads budget 2,50,000 final")
    #expect(NameFixer.display("ये कर दो और एक idea है", names: names) == "ये कर दो और एक idea है")
    #expect(NameFixer.display("app testing राहुल तुम कर लोगे wednesday तक", names: names) == "app testing Rahul तुम कर लोगे Wednesday तक")
    #expect(NameFixer.display("2.5 lakh, done!", names: names) == "2.5 lakh, done!")
    #expect(NameFixer.display("फाइव हंड्रेड यूज़र्स का टारगेट", names: names) == "500 यूज़र्स का टारगेट")
    #expect(NameFixer.display("वन थर्टी फाइव रन", names: names) == "वन थर्टी फाइव रन")
    #expect(NameFixer.display("थर्ड वीक में", names: names) == "थर्ड वीक में")
}

// MARK: Due dates (meeting on Monday 21 December 2026)

@Test(arguments: [
    ("Friday", 12, 25), ("friday तक", 12, 25), ("is shukravaar", 12, 25), ("इस शुक्रवार तक", 12, 25), ("Monday", 12, 28),
    ("next Friday", 1, 1), ("agle shukravaar tak", 1, 1), ("अगले शुक्रवार तक", 1, 1), ("next Monday", 12, 28), ("Friday next week", 1, 1),
    ("kal", 12, 22), ("कल तक", 12, 22), ("by tomorrow", 12, 22), ("parso", 12, 23), ("परसों तक", 12, 23), ("नेक्स्ट फ्राइडे", 1, 1), ("थर्सडे तक", 12, 24), ("टुमारो", 12, 22), ("फिफ्टीन्थ मार्च", 3, 15), ("day after tomorrow", 12, 23), ("aaj shaam tak", 12, 21), ("EOD", 12, 21),
    ("15 March", 3, 15), ("पंद्रह march तक", 3, 15), ("March 15th", 3, 15), ("by the 15th of March", 3, 15), ("15/3", 3, 15), ("15-3-2027", 3, 15), ("Friday 25 December", 12, 25),
    ("25 tarikh tak", 12, 25), ("पांच तारीख तक", 1, 5), ("3 din mein", 12, 24), ("in two weeks", 1, 4), ("mahine ke end tak", 12, 31), ("kal 5 baje tak", 12, 22),
])
func dueDates(_ phrase: String, _ month: Int, _ d: Int) {
    let r = DateParser(meeting: monday, timeZone: ist).parse(phrase)
    #expect(r == .init(date: day(month == 12 ? 2026 : 2027, month, d), exact: true))
}

@Test func vagueDatesAreNeverGuessed() {
    let p = DateParser(meeting: monday, timeZone: ist)
    for s in ["jaldi se jaldi", "soon", "Monday ya Tuesday", "Friday or Saturday", "launch ke baad", "after Friday", "31 February", "March", "1 December", "in a bit", "", "2-3 din mein", "दो तीन दिन में", "10-12 days", "2.5 lakh"] {
        #expect(p.parse(s) == nil, "\(s)")
    }
    for s in ["next week", "agle hafte tak", "Friday se pehle", "Friday 24 December", "har Friday", "Friday tak nahi"] { #expect(p.parse(s)?.exact == false, "\(s)") }
}

// MARK: The practice meeting

private struct Fixture: Decodable { let lines: [[String]]; let items: [RawItem] }
private func load(_ name: String) throws -> (NoteChecker, [RawItem], [TranscriptLine], [Speaker]) {
    let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Fixtures/gemma-\(name).json")
    let f = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    let speakers = names.enumerated().map { Speaker(id: $0.offset, name: $0.element, isWearer: $0.offset == 0) }
    let lines = f.lines.map { l -> TranscriptLine in
        let p = l[0].split(separator: ":").map { Double($0)! }, start = p[0] * 60 + p[1]
        return TranscriptLine(id: UUID(), start: start, end: start + 4, speaker: names.firstIndex(of: l[1]), text: l[2], isFinal: true)
    }
    return (NoteChecker(lines: lines, speakers: speakers, names: names, meeting: monday, timeZone: ist), f.items, lines, speakers)
}
private func raw(_ t: NoteItem.Kind, _ about: String, _ text: String, owner: String? = nil, due: String? = nil, _ q: String, _ ts: String) -> RawItem {
    RawItem(t: t, about: about, text: text, owner: owner, due: due, q: q, ts: ts)
}

@Test func inventedItemsAreDropped() throws {
    let (c, _, _, _) = try load("asr")
    #expect(c.check([raw(.decision, "office", "The team will move offices", "हम office move कर रहे हैं", "01:00")]).isEmpty)
    #expect(c.check([raw(.decision, "office", "The team will move offices", "", "01:00")]).isEmpty)
}

@Test func oneWrongDigitIsCaught() throws {
    let (c, _, _, _) = try load("asr")
    let i = c.check([raw(.decision, "launch date", "Launch on 16 March", "done तो launch सोलह march को होगा", "00:30")])
    #expect(i.allSatisfy { $0.needsCheck && !$0.text.contains("16") })
}

@Test func nobodyOwnsTheDeck() throws {
    let (c, _, _, _) = try load("asr")
    let i = c.check([raw(.action, "feedback deck", "Rahul will make the customer feedback deck", owner: "Rahul", "customer feedback का एक deck भी चाहिए investors के लिए कोई बना देगा", "01:30")])
    #expect(i.first?.owner == .open)
    #expect(i.first?.text == "feedback deck", "the sentence may not name the refused owner either")
}

@Test func promisesNameTheirSpeaker() throws {
    let (c, _, _, _) = try load("noisy")      // here the speech model wrote में for मैं
    let i = c.check([raw(.action, "landing page", "Build the landing page", "पेज में बना दूंगा", "00:36")])
    #expect(i.first?.owner == .speaker(1))
    for s in ["main bana dunga", "मैं कर लेती हूं", "करवा लूँगी", "I'll do it", "kar leti hoon", "आई विल डू इट"] { #expect(NoteChecker.promises(s), "\(s)") }
    for s in ["कोई बना देगा", "तुम कर लोगे", "wednesday तक नहीं होगा", "सब clear है", "वो लोग होंगी", "main nahi kar paunga", "आइडिया अच्छा है"] { #expect(!NoteChecker.promises(s), "\(s)") }
}

@Test func vikramIsNeverASpeaker() throws {
    let (c, _, _, speakers) = try load("asr")
    let i = c.check([raw(.action, "legal", "Follow up with legal team", owner: "Vikram", "विक्रम से भी बात हुई थी", "02:09")])
    #expect(i.first?.owner == .person("Vikram") && i.first!.needsCheck && !speakers.contains { $0.name == "Vikram" })
}

@Test func laterDateAndOwnerWin() throws {
    let (c, _, _, _) = try load("asr")
    let i = c.check([
        raw(.decision, "launch date", "Launch on 15 March", "launch पंद्रह march को होगा", "00:30"),
        raw(.action, "app testing", "Test the app", owner: "Rahul", due: "wednesday तक", "app testing राहुल तुम कर लोगे wednesday तक", "01:51"),
        raw(.decision, "launch date", "Launch on 22 March", "launch बाईस march कर देते हैं", "02:17"),
        raw(.action, "app testing", "Test the app", owner: "Priya", due: "thursday तक", "testing मैं कर लेती हूं thursday तक", "02:37"),
    ])
    #expect(i.map(\.text) == ["Launch on 22 March", "Test the app"])
    #expect(i.map(\.changedFrom) == ["15 March", "Rahul, Wednesday"])
    #expect(i[1].owner == .speaker(0) && i[1].due?.date == day(2026, 12, 24))
    #expect(i.allSatisfy { !$0.needsCheck })
}

@Test func differentTasksWithOneLabelBothSurvive() throws {
    let (c, _, _, _) = try load("asr")
    let i = c.check([
        raw(.action, "launch", "Build the landing page", "landing page मैं बना दूंगा friday तक", "00:36"),
        raw(.action, "launch", "Sign the vendor contract", "vendor contract मैं sign करवा लूंगी अगले शुक्रवार तक", "01:03"),
    ])
    #expect(i.count == 2)
}

@Test func aDroppedIdeaReplacesTheDecision() throws {
    let (c, _, _, _) = try load("asr")
    let i = c.check([
        raw(.decision, "referral program", "Launch a referral program", "referral program भी launch के साथ कर दें", "01:10"),
        raw(.dropped, "referral program", "Referral program", "हां छोड़ो referral अभी नहीं करते", "01:23"),
    ])
    #expect(i.map(\.kind) == [.dropped])
}

@Test func userEditsSurviveARewrite() throws {
    let (c, _, _, _) = try load("asr")
    let notes = [raw(.action, "feedback deck", "Make the feedback deck", "customer feedback का एक deck भी चाहिए", "01:30"),
                 raw(.action, "landing page", "Build the landing page", due: "friday तक", "landing page मैं बना दूंगा friday तक", "00:36")]
    var mine = c.check(notes)
    mine[0].isDone = true; mine[1].owner = .speaker(2); mine[1].ownerSetByUser = true
    let same = NoteChecker.keepingEdits(from: mine, in: c.check(notes), names: names)
    #expect(same == mine)
    let gone = NoteChecker.keepingEdits(from: mine, in: [], names: names)
    #expect(gone.count == 2 && gone.allSatisfy(\.needsCheck))
}

// MARK: A second meeting, so the rules are not just fitted to the first

private let clinic: [(Double, Int, String)] = [
    (5, 0, "तो clinic की opening पांच जनवरी को रखें"), (10, 1, "हाँ पांच जनवरी ठीक है"), (15, 2, "posters का काम मैं देख लूंगी सोमवार तक"),
    (22, 0, "doctor की hiring का क्या हुआ"), (28, 1, "अर्जुन से पूछना पड़ेगा वो अभी छुट्टी पर है"), (35, 0, "फातिमा तुम machine का order दे दोगी कल तक"),
    (41, 2, "हाँ दे दूंगी"), (50, 1, "rent पैंतालीस हज़ार महीना final हुआ है"), (58, 0, "और एक app भी बनवा लें patients के लिए"),
    (64, 1, "नहीं यार app रहने दो अभी"), (70, 0, "ठीक है app नहीं"), (80, 2, "सुनो electrician पांच को नहीं आएगा opening आठ जनवरी कर दो"),
    (86, 0, "ठीक है आठ जनवरी final"), (95, 0, "insurance के papers भी किसी को जमा करने हैं महीने के अंत तक"), (103, 1, "staff training मैं ले लूंगा opening से पहले"),
]
private func clinicChecker() -> NoteChecker {
    let who = ["Karan", "Rohit", "Fatima"].enumerated().map { Speaker(id: $0.offset, name: $0.element, isWearer: $0.offset == 0) }
    let lines = clinic.map { TranscriptLine(id: UUID(), start: $0.0, end: $0.0 + 4, speaker: $0.1, text: $0.2, isFinal: true) }
    return NoteChecker(lines: lines, speakers: who, names: ["Arjun"], meeting: monday, timeZone: ist)
}

@Test func goodNotesPassUntouched() {
    let i = clinicChecker().check([
        raw(.decision, "opening date", "The clinic opens on January 5th", "clinic की opening पांच जनवरी को रखें", "00:05"),
        raw(.action, "posters", "Get the posters done", owner: "Fatima", due: "सोमवार तक", "posters का काम मैं देख लूंगी सोमवार तक", "00:15"),
        raw(.question, "doctor hiring", "Arjun must be asked about hiring a doctor", "अर्जुन से पूछना पड़ेगा", "00:28"),
        raw(.action, "machine order", "Fatima will order the machine", owner: "Fatima", due: "कल तक", "फातिमा तुम machine का order दे दोगी कल तक", "00:35"),
        raw(.decision, "rent", "Rent is 45,000 a month", "rent पैंतालीस हज़ार महीना final हुआ है", "00:50"),
        raw(.dropped, "patient app", "An app for patients", "नहीं यार app रहने दो अभी", "01:04"),
        raw(.decision, "opening date", "The opening moves to 8 January", "opening आठ जनवरी कर दो", "01:20"),
        raw(.action, "insurance papers", "Submit the insurance papers", due: "महीने के अंत तक", "insurance के papers भी किसी को जमा करने हैं महीने के अंत तक", "01:35"),
        raw(.action, "staff training", "Run the staff training", owner: "Rohit", "staff training मैं ले लूंगा", "01:43"),
    ])
    #expect(i.count == 8)
    #expect(i.filter(\.needsCheck).map(\.about) == [])
    #expect(i.first { $0.about == "opening date" }?.changedFrom == "5 January")
    #expect(i.filter { $0.kind == .action }.map(\.owner) == [.speaker(2), .speaker(2), .open, .speaker(1)])
    #expect(i.filter { $0.kind == .action }.map { $0.due?.date } == [day(2026, 12, 28), day(2026, 12, 22), day(2026, 12, 31), nil])
}

@Test func aShortReplyNamesTheOwner() {
    let who = [Speaker(id: 0, name: "Karan", isWearer: true), Speaker(id: 1, name: "Rohit", isWearer: false)]
    let lines = [(0.0, 0, "poster कौन बनाएगा"), (4, 1, "मैं कर दूंगा")].map { TranscriptLine(id: UUID(), start: $0.0, end: $0.0 + 3, speaker: $0.1, text: $0.2, isFinal: true) }
    let c = NoteChecker(lines: lines, speakers: who, meeting: monday, timeZone: ist)
    #expect(c.check([raw(.action, "poster", "Make the poster", owner: "Rohit", "poster कौन बनाएगा", "00:00")]).first?.owner == .speaker(1))
}

@Test func badNotesAreCaught() {
    let c = clinicChecker()
    let deck = c.check([raw(.point, "insurance papers", "Rohit will submit the insurance papers", "insurance के papers भी किसी को जमा करने हैं", "01:35")])
    #expect(deck.first?.needsCheck == true && deck.first?.text == "insurance papers")
    #expect(c.check([raw(.action, "insurance papers", "Submit the papers", owner: "Karan", "insurance के papers भी किसी को जमा करने हैं", "01:35")]).first?.owner == .open)
    #expect(c.check([raw(.action, "insurance papers", "Submit the papers", owner: "Open", "insurance के papers भी किसी को जमा करने हैं", "01:35")]).first?.owner == .open)
    #expect(c.check([raw(.decision, "rent", "Rent is 54,000 a month", "rent पैंतालीस हज़ार महीना final हुआ है", "00:50")]).first?.needsCheck == true)
    let money = c.check([raw(.decision, "rent", "Rent is 45,000", due: "पैंतालीस हज़ार", "rent पैंतालीस हज़ार महीना final हुआ है", "00:50")])
    #expect(money.first?.due == nil)
    #expect(c.check([raw(.action, "hiring", "Hire a doctor", owner: "Arjun", "अर्जुन से पूछना पड़ेगा", "00:28")]).first?.needsCheck == true)
    let moved = c.check([raw(.decision, "opening date", "The clinic opens on January 5th", "clinic की opening पांच जनवरी को रखें", "00:05"),
                         raw(.decision, "opening date", "The electrician is away, so make it 8 January", "electrician पांच को नहीं आएगा opening आठ जनवरी कर दो", "01:20")])
    #expect(moved.count == 1 && moved.first?.changedFrom == "5 January")
}

// MARK: What Gemma 4 E2B really wrote

@Test(arguments: ["asr", "roman", "noisy"])
func realOutputNeverShowsAnythingUnsaid(_ name: String) throws {
    let (c, items, lines, _) = try load(name)
    let out = c.check(items)
    for i in out {
        print(name, "|", i.kind, "|", i.text, "|", i.owner, "|", i.due.map { "\($0.spoken) → \($0.date?.formatted(.iso8601.year().month().day()) ?? "?")" } ?? "-", "|", i.time.clock, "|", i.changedFrom ?? "-", i.needsCheck ? "| CHECK" : "")
        #expect(lines.first { $0.id == i.line }!.text.contains(i.quote))
        #expect(!i.text.contains("January") && i.due?.spoken != "January")
    }
    #expect(!out.contains { $0.kind == .action && $0.owner != .open && $0.about.contains("Deck") })
    #expect(out.filter { $0.kind == .decision && $0.about.hasPrefix("Launch") }.count == 1)
    if name != "noisy" {
        let testing = try #require(out.first { $0.about == "App Testing" })
        #expect(testing.owner == .speaker(0) && testing.due?.date == day(2026, 12, 24) && testing.changedFrom == "Rahul, Wednesday")
    } else {
        #expect(out.map(\.about) == ["Budget Finalization", "Contract Signing", "Testing Target", "Testing Execution", "Launch Date Change"], "nothing real is lost")
    }
}

/// A newer prompt: the label changes between mentions of one task, and one due date is copied from the prompt's example.
@Test(arguments: ["asr", "roman", "noisy"])
func newerOutputKeepsOneTestingTask(_ name: String) throws {
    var (c, items, _, _) = try load(name)
    let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Fixtures/gemma2-\(name).json")
    items = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url)).items
    let out = c.check(items), testing = out.filter { $0.kind == .action && $0.owner != .open && $0.quote.contains(/(?i)testing|टेस्टिंग/) }
    #expect(testing.map(\.owner) == [.speaker(0)], "\(testing.map(\.text))")
    #expect(testing.first?.changedFrom?.hasPrefix("Rahul") == true)
    #expect(!out.contains { $0.due?.spoken == "कल तक" || $0.text.contains("tomorrow") })
    #expect(out.first { $0.about.lowercased().contains("page") }?.owner == .speaker(1))
    #expect(out.filter { $0.kind == .decision && $0.about.contains("launch") }.first?.changedFrom == "15 March")
}

/// Change one detail in every real note to something nobody said. Each one must lose that detail or be marked Check.
@Test(arguments: ["asr", "roman", "noisy"])
func everyTamperedDetailIsCaught(_ name: String) throws {
    let (c, items, _, _) = try load(name)
    var tampered = 0
    for (from, to) in [("22nd", "23rd"), ("15th", "16th"), ("fifty thousand", "sixty thousand"), ("five hundred", "six hundred"), ("hundred rupees", "thousand rupees"),
                       ("Friday", "Monday"), ("Wednesday", "Tuesday"), ("Thursday", "Saturday"), ("March", "April")] {
        for var r in items where r.text.contains(from) {
            r.text = r.text.replacingOccurrences(of: from, with: to); r.due = r.due.map { _ in to }; tampered += 1
            let i = c.check([r])
            #expect(i.allSatisfy { $0.needsCheck && !$0.text.contains(to) && $0.due == nil }, "\(r.text) → \(i.map(\.text))")
        }
    }
    #expect(tampered >= 4)
}

@Test func aNumberMissingItsFirstWordIsNeverCompleted() {
    #expect(NameFixer.display("ads budget डू लाख पचास हजार final", names: []) == "ads budget 2,50,000 final")
    #expect(NameFixer.display("ads budget कू लाख पचास हजार final", names: []) == "ads budget कू लाख पचास हजार final")
    #expect(NameFixer.display("एक लाख पचास हजार", names: []) == "1,50,000")
    #expect(NameFixer.display("हजार रुपये", names: []) == "1000 रुपये")
}
