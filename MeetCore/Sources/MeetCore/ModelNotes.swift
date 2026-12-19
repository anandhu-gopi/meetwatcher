import Foundation

/// What the notes model answered, as it wrote it. `items` keeps only what the meeting backs up.
public struct ModelNotes: Sendable, Equatable {
    public struct Job: Codable, Sendable, Equatable {
        public var task: String, who, when: String?, line: Int
        public init(task: String, who: String?, when: String?, line: Int) { self.task = task; self.who = who; self.when = when; self.line = line }
    }
    public struct Choice: Codable, Sendable, Equatable {
        public var decision: String, line: Int
        public init(decision: String, line: Int) { self.decision = decision; self.line = line }
    }
    public struct Idea: Codable, Sendable, Equatable {
        public var kind, what: String, line: Int      // kind: "dropped" or "open"
        public init(kind: String, what: String, line: Int) { self.kind = kind; self.what = what; self.line = line }
    }

    public var tasks: [Job], decisions: [Choice], ideas: [Idea], summary: String
    public init(tasks: [Job] = [], decisions: [Choice] = [], ideas: [Idea] = [], summary: String = "") {
        self.tasks = tasks; self.decisions = decisions; self.ideas = ideas; self.summary = summary
    }

    /// Once in a while the model repeats a row of the worked example it was shown. Such a row stays only if somebody here said it too.
    public mutating func forget(example: String, person: String, things: [String], in m: Meeting, names: [String]) {
        let said = NoteChecker.content(m.lines.map(\.text).joined(separator: " "), names: names)
        func copied(_ text: String) -> Bool {
            example.contains("\"\(text)\"") && !NoteChecker.content(text, names: names).allSatisfy { w in said.contains { Self.alike(w, $0) } }
        }
        tasks.removeAll { copied($0.task) }; decisions.removeAll { copied($0.decision) }; ideas.removeAll { copied($0.what) }
        // "Lunch was good, and parking is still open" comes from the example too, unless these things came up here.
        let spoken = Set(m.lines.flatMap { Normalizer.tokens($0.text) }.map(Normalizer.phonetic))
        let strange = things.filter { thing in      // "paint" is in "painter" and "पेंटिंग"
            let sound = Normalizer.phonetic(thing)
            return !spoken.contains { Normalizer.similarity(String($0.prefix(sound.count)), sound) >= 0.75 }
        }
        func foreign(_ text: String) -> Bool { Normalizer.tokens(text).contains { w in strange.contains { w.hasPrefix($0) } } }
        tasks.removeAll { foreign($0.task) }; decisions.removeAll { foreign($0.decision) }; ideas.removeAll { foreign($0.what) }
        summary = SummaryChecker.sentences(summary).filter { !foreign($0) }.joined(separator: " ")
        // The person in the example, too. "कभी" sounds like Kabir, so the name must have been said almost exactly.
        let sound = Normalizer.phonetic(person.lowercased()), heard = m.lines.flatMap { Normalizer.tokens($0.text) } + (names + m.speakers.map(\.name)).flatMap { Normalizer.tokens($0) }
        guard !heard.contains(where: { Normalizer.similarity(Normalizer.phonetic($0), sound) >= 0.85 }) else { return }
        tasks.removeAll { $0.task.contains(person) }; decisions.removeAll { $0.decision.contains(person) }; ideas.removeAll { $0.what.contains(person) }
        for n in tasks.indices where tasks[n].who?.contains(person) == true { tasks[n].who = nil }
        summary = SummaryChecker.sentences(summary).filter { !$0.contains(person) }.joined(separator: " ")
    }

    /// The meeting as the model reads it, one thought at a time. Its answers point at these by number, counted from 1.
    public static func thoughts(_ m: Meeting) -> [TranscriptLine] {
        m.lines.flatMap { line in NoteFinder.sentences(line.text).map { var part = line; part.text = $0; return part } }
    }

    public func items(for m: Meeting, names: [String]) -> [NoteItem] {
        let said = Self.thoughts(m)
        guard !said.isEmpty else { return [] }
        let names = m.speakers.filter { !$0.isUnnamed }.map(\.name) + names
        func topic(_ s: String) -> Set<String> { NoteChecker.content(s, names: names).subtracting(Self.empty) }
        func facts(_ s: String) -> Set<Fact> { Normalizer.facts(s, names: names, liberal: false) }
        func numbers(_ s: String) -> Set<Fact> {       // amounts, not the 22 of "22 March"
            let f = facts(s)
            return f.contains { if case .month = $0 { true } else { false } } ? [] : f.filter { if case .number(let n) = $0 { n > 1 } else { false } }
        }
        let heard = said.map { topic($0.text) }

        /// The thought that proves it. The model is often one line off, so a line with none of its words loses to the nearest one that has them.
        func proof(_ text: String, _ line: Int) -> Int {
            let at = min(max(line - 1, 0), said.count - 1), t = topic(text)
            if t.isEmpty || Self.shared(t, heard[at]) > 0 { return at }
            // First the lines beside it: Priya's "testing" two lines up, not Rahul's "app testing" from before.
            for beside in [1, 2].flatMap({ [at - $0, at + $0] }) where said.indices.contains(beside) && Self.shared(t, heard[beside]) > 0 { return beside }
            let best = said.indices.map { (Self.shared(t, heard[$0]), -abs($0 - at), $0) }.max { ($0.0, $0.1) < ($1.0, $1.1) }!
            return best.0 > 0 ? best.2 : at
        }
        /// "5:30" is written where "530" or "5.30 PM" was heard: the check must see what was heard.
        func heardTimes(_ text: String) -> String {
            text.replacing(/\b(\d{1,2}):(\d\d)\b/) { t in ["\(t.1).\(t.2)", "\(t.1)\(t.2)"].first { way in said.contains { $0.text.contains(way) } } ?? "\(t.0)" }
        }
        var clock: [String: String] = [:]       // and the screen what was written
        func raw(_ t: NoteItem.Kind, _ text: String, _ about: String, at: Int, who: String? = nil, when: String? = nil) -> RawItem {
            let asHeard = heardTimes(text)
            clock[asHeard] = text
            return RawItem(t: t, about: about, text: asHeard, owner: who, due: when, q: said[at].text, ts: said[at].start.clock)
        }

        var ideas = ideas.map { ($0, topic($0.what), proof($0.what, $0.line)) }.filter { !$0.1.isEmpty }
        // A decision with a date or an amount nobody said is no decision. Sometimes it also writes "There is nothing fixed in this transcript".
        let everything = said.reduce(into: Set(names.map(Fact.person))) { $0.formUnion(Normalizer.facts($1.text, names: names, liberal: true)) }
        func wasSaid(_ text: String) -> Bool { facts(heardTimes(text)).isSubset(of: everything) }
        var choices = decisions.map { (text: $0.decision, at: proof($0.decision, $0.line)) }.filter { wasSaid($0.text) && !$0.text.contains("transcript") }
        var jobs: [(job: Job, topic: Set<String>, at: Int)] = []
        // "Finalize the ads budget and sign the vendor contract" is two.
        let tasks = tasks.flatMap { job -> [Job] in
            let parts = job.task.components(separatedBy: " and ")
            guard parts.count == 2, let verb = parts[1].split(separator: " ").first, Self.verbs.contains(verb.lowercased()), parts.allSatisfy({ !topic(Self.label($0)).isEmpty }) else { return [job] }
            return parts.map { Job(task: $0.capitalizedFirst, who: job.who, when: job.when, line: job.line) }
        }
        for job in tasks {
            let t = topic(job.task), at = proof(job.task, job.line), promised = NoteChecker.promises(said[at].text)
            // It was dropped or left open later on, so it is not work.
            if ideas.contains(where: { idea, about, end in
                (idea.kind == "dropped" || Self.nobody(job.who) || !promised) && Self.covers(t, about) && (about.count > 1 || (0...8).contains(end - at))
            }) { continue }
            if Self.nobody(job.who) || !promised, NoteFinder.isOpen(said[at].text) { ideas.append((Idea(kind: "open", what: Self.label(job.task).capitalizedFirst + "?", line: at + 1), t, at)); continue }
            // "Target 500 beta users" and "Finalize the ads budget" are what they settled, not work for somebody.
            let amounts = numbers(job.task), settles = Self.settling.contains(Normalizer.tokens(job.task).first ?? "")
            if !promised || settles, !amounts.isEmpty || settles {
                let amount = amounts.isEmpty ? numbers(said[at].text) : amounts
                if !amount.isEmpty {
                    if !choices.contains(where: { !numbers($0.text).isDisjoint(with: amount) }) {
                        choices.append((amounts.isEmpty ? Self.label(job.task).capitalizedFirst + ": " + amount.map(NameFixer.label).joined(separator: ", ") : job.task, at))
                    }
                    continue
                }
                if choices.contains(where: { Self.shared(t, topic($0.text)) > 0 }) { continue }
            }
            jobs.append((job, t, at))
        }

        var out: [RawItem] = [], unproven = Set<String>()
        for (n, j) in jobs.enumerated() {
            // "Testing main kar leti hoon" takes over "App testing: Rahul". Only words of its own line count: the model may add some from next door.
            let own = j.topic.filter { w in heard[j.at].contains { Self.alike(w, $0) } }
            let first = jobs[..<n].first { old in
                let o = old.topic.filter { w in heard[old.at].contains { Self.alike(w, $0) } }
                return !own.isEmpty && old.at != j.at && Self.covers(o, own) && o.count - own.count <= 1
            }
            let text = first?.job.task ?? j.job.task
            if !j.topic.isEmpty, own.isEmpty { unproven.insert(text) }
            out.append(raw(.action, text, Self.label(text), at: j.at, who: Self.nobody(j.job.who) ? nil : j.job.who, when: deadline(j.job.when, at: j.at, said, heard, facts)))
        }
        out += choices.filter { c in !jobs.contains { $0.at == c.at && Self.covers(topic(c.text), $0.topic) } }.map { raw(.decision, $0.text, Self.label($0.text), at: $0.at) }
        out += ideas.map { raw($0.0.kind == "dropped" ? .dropped : .question, $0.0.what, $0.0.what, at: $0.2) }
        let found = NoteChecker(lines: said, speakers: m.speakers, names: names, meeting: m.startedAt).check(out).map {
            var item = $0
            if unproven.contains(item.text) { item.needsCheck = true }
            item.text = clock[item.text] ?? item.text
            return item
        }
        // The model skips a decision or an open question now and then. What only the phrase rules noticed is added, to be checked.
        // Not their to-dos: in everyday talk most of those are wrong.
        let rules = NoteChecker(lines: m.lines, speakers: m.speakers, names: names, meeting: m.startedAt).check(NoteFinder(lines: m.lines, speakers: m.speakers, names: names).find())
        let missed = rules.filter { rule in
            let about = topic(rule.about), amount = numbers(rule.text), details = facts(rule.text)
            return (rule.kind == .decision || rule.kind == .question) && !about.isEmpty && !found.contains {
                Self.shared(about, topic($0.text + " " + $0.quote)) * 2 >= about.count || !numbers($0.text).isDisjoint(with: amount)
                    || ($0.kind == rule.kind && !details.isEmpty && (details.isSubset(of: facts($0.text)) || (!facts($0.text).isEmpty && facts($0.text).isSubset(of: details))))      // "लॉन्च 22 मार्च" is "The launch is on March 22nd"
            }
        }
        return (found + missed.map { var item = $0; item.needsCheck = true; return item }).sorted { $0.time < $1.time }
    }

    /// The day must be in the same thought, or in one beside it that holds nothing else: "The meeting is today. We need to prepare" sets no deadline.
    private func deadline(_ when: String?, at: Int, _ said: [TranscriptLine], _ heard: [Set<String>], _ facts: (String) -> Set<Fact>) -> String? {
        guard let when, !Self.nobody(when) else { return nil }
        let f = facts(when), isDay = f.contains { switch $0 { case .month, .weekday, .dayOffset: true; default: false } }
        guard isDay || !Self.periods.isDisjoint(with: Normalizer.tokens(when)) else { return nil }
        let near = [at, at + 1, at - 1].filter { said.indices.contains($0) && ($0 == at || heard[$0].isEmpty || heard[at].isEmpty) }
        let words = Set(Normalizer.tokens(when))
        return near.contains { f.isEmpty ? words.isSubset(of: Normalizer.tokens(said[$0].text)) : f.isSubset(of: facts(said[$0].text)) } ? when : nil
    }

    private static func alike(_ a: String, _ b: String) -> Bool { a == b || (min(a.count, b.count) > 3 && Normalizer.similarity(a, b) >= 0.7) }
    private static func shared(_ a: Set<String>, _ b: Set<String>) -> Int { a.filter { x in b.contains { alike(x, $0) } }.count }
    private static func covers(_ big: Set<String>, _ small: Set<String>) -> Bool { !small.isEmpty && shared(small, big) == small.count }
    /// "You should fix it" names nobody either.
    private static func nobody(_ who: String?) -> Bool {
        ["", "null", "none", "nobody", "someone", "somebody", "anyone", "we", "they", "everyone", "team", "the team", "-",
         "you", "i", "me", "us", "he", "she", "him", "her", "both", "all", "one of them", "one of us"].contains((who ?? "").lowercased().trimmingCharacters(in: .whitespaces))
    }
    /// "Make the landing page" → "landing page"
    private static func label(_ text: String) -> String {
        let w = text.split(separator: " ").map(String.init).drop { ["the", "a", "an"].contains($0.lowercased()) }
        let rest = w.dropFirst(w.count > 1 && verbs.contains(w.first!.lowercased()) ? 1 : 0).drop { ["the", "a", "an", "for", "into", "with"].contains($0.lowercased()) }
        return rest.prefix(4).joined(separator: " ").trimmingCharacters(in: .punctuationCharacters)
    }
    private static func set(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }
    private static let settling = set("finalize finalise set decide fix confirm keep target agree")
    private static let verbs = settling.union(set("make create prepare do get sign test write send call book build check review design draft find fetch share update take look plan hire buy order schedule arrange collect complete finish handle talk think"))
    private static let periods = Set("week weekend month weeks days hafte हफ्ते वीक महीने mahine मंथ".split(separator: " ").map { Normalizer.fold(String($0)) })
    private static let empty = Set(["take", "look", "something", "some", "also", "um", "uh", "next", "अगले", "अगली", "agle", "agli", "नेक्स्ट", "by", "until"].map { NoteChecker.content($0, names: []) }.joined())
}

private extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }
