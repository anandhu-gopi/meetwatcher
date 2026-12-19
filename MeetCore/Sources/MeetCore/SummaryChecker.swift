import Foundation

/// Removes every summary sentence that says something the meeting did not.
public enum SummaryChecker {
    private static let moved = Set("from instead changed moved shifted earlier originally postponed".split(separator: " ").map(String.init))
    private static let refused = Set("dropped drop not skip skipped rejected against later postponed without no considered".split(separator: " ").map(String.init))

    public static func keep(_ summary: String, of m: Meeting, names: [String]) -> String? {
        var said = m.lines.reduce(into: Set<Fact>()) { $0.formUnion(Normalizer.facts($1.text, names: names, liberal: true)) }
        for case .number(let n) in said where (100..<2400).contains(n) && n.truncatingRemainder(dividingBy: 100) < 60 {      // "530" was said, 5:30 is written
            said.formUnion([.number((n / 100).rounded(.down)), .number(n.truncatingRemainder(dividingBy: 100))])
        }
        for l in m.lines {       // and so was "5.30 PM"
            for t in l.text.matches(of: /\b([01]?\d|2[0-3])[.:]([0-5]\d)\b/) { said.formUnion([.number(Double(t.1)!), .number(Double(t.2)!)]) }
        }
        let heard = Set(m.lines.flatMap { Normalizer.tokens($0.text) }.map(Normalizer.phonetic)), people = Set((names + m.speakers.map(\.name)).flatMap { Normalizer.tokens($0) })
        func facts(_ s: String) -> Set<Fact> { Normalizer.facts(s.replacing(/Speaker \d+/, with: "Speaker"), names: names, liberal: false) }
        let notes = m.items.filter { !$0.isRemoved }, now = notes.reduce(into: Set<Fact>()) { $0.formUnion(facts($1.text + " " + ($1.due?.spoken ?? "") + " " + m.name(of: $1.owner))) }
        let old = notes.reduce(into: Set<Fact>()) { $0.formUnion(facts($1.changedFrom ?? "")) }.subtracting(now)
        let dropped = notes.filter { $0.kind == .dropped }.map { NoteChecker.content($0.about, names: names) }

        // "Testing ends on 22 March" is wrong when only the launch was said with that day, so a day needs one of its own words in the same line.
        // "The meeting is on / um December / 19" is one thought: a line with nothing but a date belongs to the one before.
        let lines = m.lines.reduce(into: [(Set<Fact>, Set<String>)]()) { all, l in
            let f = Normalizer.facts(l.text, names: names, liberal: true), words = NoteChecker.content(l.text, names: names).subtracting(["um", "uh", "hm"])
            if words.isEmpty, !all.isEmpty { all[all.count - 1].0.formUnion(f) } else { all.append((f, words)) }
        }
        func fits(_ part: String) -> Bool {
            let day = facts(part).filter { switch $0 { case .month, .weekday: true; default: false } }, about = NoteChecker.content(part, names: names)
            return day.isEmpty || about.isEmpty || lines.contains { f, words in
                day.isSubset(of: f) && about.contains { a in words.contains { Normalizer.similarity(a, $0) >= 0.6 } }
            }
        }
        /// "Rahul will do testing" when the to-dos say that Priya does it now.
        let jobs = notes.filter { $0.kind == .action && $0.owner != .open }.map { (who: m.name(of: $0.owner), about: NoteChecker.content($0.text, names: names).subtracting(["do"])) }
        func givenAway(_ part: String) -> Bool {
            let named = Set(jobs.map(\.who)).union(m.speakers.map(\.name)).union(names).filter { part.contains($0) }
            guard part.contains(" will "), named.count == 1, let who = named.first else { return false }
            let words = NoteChecker.content(part, names: names), same = jobs.filter { job in !job.about.isEmpty && job.about.allSatisfy { a in words.contains { Normalizer.similarity(a, $0) >= 0.7 } } }
            return !same.isEmpty && !same.contains { $0.who == who }
        }
        let checked = sentences(summary).compactMap { s -> String? in
            let parts = s.components(separatedBy: ", and "), good = parts.filter { fits($0) && !givenAway($0) }
            guard good.count < parts.count else { return s }
            guard let first = good.first else { return nil }
            let text = ([first.prefix(1).uppercased() + first.dropFirst()] + good.dropFirst()).joined(separator: ", and ")
            return ".?!".contains(text.last!) ? text : text + "."
        }

        let kept = checked.filter { s in
            let words = Set(Normalizer.tokens(s)), f = facts(s)
            guard f.isSubset(of: said), !s.contains("transcript"), s.firstMatch(of: /^(Nothing\b|No (\w+ ){0,2}(tasks|decisions|plans)\b)/) == nil else { return false }      // "No tasks were found" says nothing
            if !f.isDisjoint(with: old), words.isDisjoint(with: moved) { return false }
            if words.isDisjoint(with: refused), dropped.contains(where: { !$0.isEmpty && $0.isSubset(of: NoteChecker.content(s, names: names)) }) { return false }
            // A capital inside a sentence is a name. Short forms like SIP are spelled out in Hindi letters, so they can't be compared.
            return s.split(separator: " ").dropFirst().allSatisfy { part in
                let w = part.trimmingCharacters(in: .punctuationCharacters).replacingOccurrences(of: "'s", with: "").replacingOccurrences(of: "’s", with: "")
                guard let first = w.first, first.isUppercase, w.count > 1, w != w.uppercased(), facts(w).isEmpty, Normalizer.month(w.lowercased()) == nil else { return true }
                guard !["Hindi", "English", "Speaker"].contains(w), !people.contains(w.lowercased()) else { return true }
                let sound = Normalizer.phonetic(w)
                return heard.contains { Normalizer.similarity($0, sound) >= 0.6 }
            }
        }
        // What came out of a short meeting is often what was told already.
        let new = kept.reduce(into: [String]()) { all, s in
            let before = all.joined(separator: " "), told = NoteChecker.content(before, names: names), words = NoteChecker.content(s, names: names)
            let again = words.filter { w in told.contains { Normalizer.similarity(w, $0) >= 0.7 } }
            if words.isEmpty || Double(again.count) < 0.8 * Double(words.count) || !facts(s).isSubset(of: facts(before)) { all.append(s) }
        }
        guard var text = new.isEmpty ? nil : new.map({ credited($0, m, names) }).joined(separator: " ") else { return nil }
        if text.hasPrefix("They also ") { text = "They " + text.dropFirst("They also ".count) }      // the sentence before it was removed
        return text
    }

    private static let telling = Set("mentioned said told asked described explained talked showed suggested shared noted reported wondered pointed".split(separator: " ").map(String.init))

    /// "Speaker 1 mentioned a hallucination" when Speaker 2 said all of it: the two names change places. Left alone when the words don't tell.
    private static func credited(_ s: String, _ m: Meeting, _ names: [String]) -> String {
        guard let named = m.speakers.first(where: { s.hasPrefix($0.name + " ") }),
              let verb = s.dropFirst(named.name.count).split(separator: " ").first, telling.contains(String(verb)) else { return s }
        let people = names + m.speakers.map(\.name)
        let about = NoteChecker.content(s.replacing(/Speaker \d+/, with: ""), names: people).subtracting(NoteChecker.content(telling.joined(separator: " "), names: []))
        let score = Dictionary(uniqueKeysWithValues: m.speakers.map { sp in
            let heard = m.lines.filter { $0.speaker == sp.id }.reduce(into: Set<String>()) { $0.formUnion(NoteChecker.content($1.text, names: people)) }
            return (sp.id, about.filter { w in heard.contains { Normalizer.similarity(w, $0) >= 0.7 } }.count)
        })
        guard let other = m.speakers.filter({ $0.id != named.id }).max(by: { score[$0.id]! < score[$1.id]! }), score[other.id]! >= 3, score[named.id]! * 3 <= score[other.id]! else { return s }
        return s.replacingOccurrences(of: named.name, with: "\u{1}").replacingOccurrences(of: other.name, with: named.name).replacingOccurrences(of: "\u{1}", with: other.name)
    }

    static func sentences(_ s: String) -> [String] {
        var out = [""]
        for w in s.split(whereSeparator: \.isWhitespace) {
            out[out.count - 1] += (out[out.count - 1].isEmpty ? "" : " ") + w
            if let end = w.last, ".?!".contains(end) { out.append("") }
        }
        return out.filter { !$0.isEmpty }
    }
}
