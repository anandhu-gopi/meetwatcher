import Foundation

/// One item exactly as the notes model wrote it. Nothing in it is trusted yet.
public struct RawItem: Codable, Sendable, Equatable {
    public var t: NoteItem.Kind
    public var about, text, q, ts: String
    public var owner, due: String?

    public init(t: NoteItem.Kind, about: String, text: String, owner: String? = nil, due: String? = nil, q: String, ts: String) {
        self.t = t; self.about = about; self.text = text; self.owner = owner; self.due = due; self.q = q; self.ts = ts
    }
}

/// Keeps only what the transcript backs up. See docs/BACKEND.md, section 6.
public struct NoteChecker: Sendable {
    private let lines: [TranscriptLine], speakers: [Speaker], names: [String], dates: DateParser
    private let said: [Set<Fact>]        // every detail heard in each line
    private let speech: [Normalizer.Speech]

    public init(lines: [TranscriptLine], speakers: [Speaker], names: [String] = [], meeting: Date, timeZone: TimeZone = .current) {
        self.lines = lines; self.speakers = speakers
        let real = speakers.map(\.name).filter { $0 != "You" && !$0.hasPrefix("Speaker ") }
        let all = real + names.filter { !real.contains($0) }
        self.names = all
        dates = DateParser(meeting: meeting, timeZone: timeZone)
        said = lines.map { Normalizer.facts($0.text, names: all, liberal: true) }
        speech = lines.map { Normalizer.Speech($0.text) }
    }

    public func check(_ raw: [RawItem]) -> [NoteItem] {
        let items = raw.compactMap(verify).enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
        return latestWins(items)
    }

    // MARK: Evidence

    private func verify(_ r: RawItem) -> NoteItem? {
        guard let quoted = locate(r) else { return nil }
        let textFacts = facts(r.text), dueFacts = facts(r.due ?? ""), details = textFacts.union(dueFacts).filter { if case .person = $0 { false } else { true } }

        // A small model sometimes pairs the right note with the wrong quote. If one other line holds every detail, that is the evidence.
        var at = quoted
        if !details.isSubset(of: heard(around: quoted)) {
            let pointedAt = seconds(r.ts).flatMap { s in lines.indices.min { abs(lines[$0].start - s) < abs(lines[$1].start - s) } }
            let topic = Self.content(r.text + " " + r.about, names: names)
            let others = [pointedAt].compactMap { $0 } + Array(lines.indices.dropFirst(quoted + 1)) + lines.indices.prefix(quoted).reversed()
            at = others.first { details.isSubset(of: said[$0]) && ($0 == pointedAt || !topic.isDisjoint(with: Self.content(lines[$0].text, names: names))) } ?? quoted
        }

        let nearby = heard(around: at)
        var check = !textFacts.isSubset(of: nearby) || Normalizer.tokens(r.q).count < 2
        var text = r.text
        let everything = said.reduce(into: Set(names.map(Fact.person))) { $0.formUnion($1) }
        if !textFacts.isSubset(of: everything), !r.about.isEmpty { text = r.about }   // it states something nobody said at all

        var owner = Owner.open
        if r.t == .action {
            let (found, refused, disagrees) = self.owner(r.owner, at: at)
            owner = found; check = check || disagrees
            if case .person = found { check = true }                                  // not in the meeting, so nobody here said yes for them
            if let refused, textFacts.contains(.person(refused)), !r.about.isEmpty { text = r.about }
        }
        // "Priya will make the deck" names an owner too, in any kind of note.
        for person in Self.committed(in: r.text, names: names) where self.owner(person, at: at).refused != nil {
            check = true; if !r.about.isEmpty { text = r.about }
        }

        var due: DueDate?
        if r.t == .action, let spoken = r.due?.trimmingCharacters(in: .whitespacesAndNewlines), !spoken.isEmpty {
            if dueFacts.isEmpty ? range(at, 2).contains(where: { speech[$0].contains(.init(spoken)) >= 0.85 }) : dueFacts.isSubset(of: nearby) {
                let day = dates.parse(spoken)
                due = DueDate(spoken: spoken, date: day?.date); check = check || day?.exact != true
            } else { check = true }                                                   // an invented date is never shown
        }
        let line = lines[at], verbatim = at == quoted && line.text.contains(r.q)
        return NoteItem(id: UUID(), kind: r.t, about: r.about, text: text, owner: owner, due: due, quote: verbatim ? r.q : line.text,
                        line: line.id, time: line.start, needsCheck: check)
    }

    /// The line the quote came from: near the stated time if possible, anywhere if the match is strong, otherwise none.
    private func locate(_ r: RawItem) -> Int? {
        let length = Normalizer.tokens(r.q).count, t = seconds(r.ts)
        guard length > 0 else { return nil }
        let quote = Normalizer.Speech(r.q)
        func best(_ range: [Int], atLeast: Double, joined: Bool = false) -> Int? {
            let scored = range.map { i in (i, (joined && i + 1 < lines.count ? speech[i] + speech[i + 1] : speech[i]).contains(quote)) }
            return scored.filter { $0.1 >= atLeast }.max { a, b in
                a.1 != b.1 ? a.1 < b.1 : abs(lines[a.0].start - (t ?? 0)) > abs(lines[b.0].start - (t ?? 0))
            }?.0
        }
        let near = lines.indices.filter { i in t.map { abs(lines[i].start - $0) <= 60 } ?? true }
        return best(near, atLeast: 0.85) ?? best(near, atLeast: 0.85, joined: true) ?? (length >= 3 ? best(Array(lines.indices), atLeast: 0.9) : nil)
    }

    private func facts(_ s: String) -> Set<Fact> { Normalizer.facts(s, names: names, liberal: false) }
    private func range(_ i: Int, _ n: Int) -> ClosedRange<Int> { max(0, i - n)...min(lines.count - 1, i + n) }
    /// Everything said within two lines, plus who was speaking.
    private func heard(around i: Int) -> Set<Fact> {
        range(i, 2).reduce(into: []) { all, k in
            all.formUnion(said[k])
            if let s = lines[k].speaker, let name = speakers.first(where: { $0.id == s })?.name { all.insert(.person(name)) }
        }
    }
    private func seconds(_ ts: String) -> TimeInterval? {
        let p = ts.split(separator: ":").map { Double($0) }
        return p.count < 2 || p.contains(nil) ? nil : p.reduce(0) { $0 * 60 + $1! }
    }

    // MARK: Owner

    /// `refused` is the name the model gave if it was not accepted.
    private func owner(_ claimed: String?, at i: Int) -> (Owner, refused: String?, disagrees: Bool) {
        var claim = (claimed ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if ["open", "none", "null", "nobody", "no one", "someone", "unassigned", "unknown", "n/a", "tbd", "-"].contains(claim.lowercased()) { claim = "" }
        let speaker = speakers.first { $0.name.caseInsensitiveCompare(claim) == .orderedSame }
            ?? Normalizer.tokens(claim).lazy.compactMap { NameMatcher.match($0, in: names) }.first.flatMap { n in speakers.first { $0.name == n } }
        let claimed = speaker?.name ?? Normalizer.tokens(claim).lazy.compactMap { NameMatcher.match($0, in: names) }.first

        if Self.promises(lines[i].text), let me = lines[i].speaker {                 // "main bana dunga": the person talking
            let other = !claim.isEmpty && speaker?.id != me
            return (.speaker(me), other ? claimed ?? claim : nil, other)
        }
        guard !claim.isEmpty else { return (.open, nil, false) }
        // "Who takes the landing page?" – "Main kar dunga." The answer must be a short reply or be about the same thing.
        let topic = Self.content(lines[i].text, names: names)
        if let speaker, range(i, 2).contains(where: { k in
            k > i && lines[k].speaker == speaker.id && Self.promises(lines[k].text)
                && (Normalizer.tokens(lines[k].text).count <= 5 || !topic.isDisjoint(with: Self.content(lines[k].text, names: names)))
        }) { return (.speaker(speaker.id), nil, false) }
        let named = range(i, 1).contains { k in
            claimed.map { said[k].contains(.person($0)) } ?? Normalizer.tokens(lines[k].text).contains { Normalizer.phonetic($0) == Normalizer.phonetic(claim) }
        }
        guard named else { return (.open, claimed ?? claim, false) }
        return (speaker.map { .speaker($0.id) } ?? .person(claimed ?? claim), nil, false)
    }

    private static func committed(in text: String, names: [String]) -> [String] {
        let t = Normalizer.tokens(text)
        return zip(t, t.dropFirst()).compactMap { ["will", "to", "shall", "should", "must", "agreed", "is", "has"].contains($1) ? NameMatcher.match($0, in: names) : nil }
    }

    /// "I will do it", by verb ending: the speech models write मैं ("I") as में ("in"), so the pronoun cannot be trusted.
    static func promises(_ text: String) -> Bool {
        let s = Normalizer.fold(text)
        func has(_ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
        if has("(^|\\s)(नहीं|nahi|nahin|not|won['’]t|can['’]t|cannot)(?![\\p{L}\\p{M}])") { return false }
        return has("(ूं|ुं|उं|ऊं|(?<!ह)ों)ग[ाी](?![\\p{L}\\p{M}])") || has("(ता|ती|रहा|रही) हूं(?![\\p{L}\\p{M}])")
            || has("(^|\\s)\\p{L}*(unga|ungi|oonga|oongi)(?!\\p{L})") || has("(ta|ti|raha|rahi) (hoon|hun|hu|hoo)(?!\\p{L})")
            || has("(^|\\s)(i['’]?ll|i will|i shall|i can|let me|i['’]?m going to|i am going to)(?!\\p{L})")
            || has("(^|\\s)(आ[इई] ?विल|आ[इई] ?ल|आ[इई] कैन|लेट मी)(?![\\p{L}\\p{M}])")
    }

    // MARK: Latest wins

    private func latestWins(_ items: [NoteItem]) -> [NoteItem] {
        var kept: [NoteItem] = []
        for var new in items {
            // All of them, newest first: an older "Rahul tests" can sit behind a "testing won't happen by Wednesday".
            while let i = kept.lastIndex(where: { replaces(new, $0) }) {
                let old = kept.remove(at: i)
                if new.kind == old.kind {
                    new.changedFrom = new.changedFrom ?? difference(old, new) ?? old.changedFrom
                    if new.kind == .action {
                        if new.owner == .open { new.owner = old.owner }
                        if new.due == nil, new.owner == old.owner, let due = old.due { new.due = due; new.needsCheck = new.needsCheck || old.needsCheck }
                    }
                }
            }
            kept.append(new)
        }
        return kept
    }

    private func replaces(_ new: NoteItem, _ old: NoteItem) -> Bool {
        if new.kind == .point || old.kind == .point { return new.kind == old.kind && new.line == old.line && new.text == old.text }
        let allowed = new.kind == old.kind || new.kind == .dropped || old.kind == .dropped || old.kind == .question
        return allowed && (Self.sameTopic(new, old, names: names) || movesTheDay(new, old) || refersBack(new, old))
    }

    /// "App testing: Rahul" … "testing main kar leti hoon": the later, shorter name means the same task, whatever the model labelled it.
    /// Both the note and the spoken line must agree, so "beta testing target" and "testing" stay apart.
    private func refersBack(_ new: NoteItem, _ old: NoteItem) -> Bool {
        guard new.kind == .action, old.kind == .action else { return false }
        func shorter(_ a: String, _ b: String) -> Bool {
            let x = Self.content(a, names: names), y = Self.content(b, names: names)
            return !x.isEmpty && x.isSubset(of: y) && y.count - x.count <= 1
        }
        return shorter(new.text, old.text) && shorter(new.quote, old.quote)
    }

    /// Same label, same kind, another day: "Launch on 15 March" → "Holi is close, let's do 22 March".
    private func movesTheDay(_ new: NoteItem, _ old: NoteItem) -> Bool {
        guard new.kind == .decision, old.kind == .decision, Self.content(new.about, names: names) == Self.content(old.about, names: names) else { return false }
        func days(_ i: NoteItem) -> (month: Bool, week: Bool) {
            let f = facts(i.text)
            return (f.contains { if case .month = $0 { true } else { false } }, f.contains { switch $0 { case .weekday, .dayOffset: true; default: false } })
        }
        let a = days(new), b = days(old)
        return (a.month && b.month) || (a.week && b.week)
    }

    /// Two notes are about one thing if their labels agree and their sentences do too. The label alone is not enough:
    /// "Write the launch email" and "Book the launch venue" can both be labelled "launch".
    static func sameTopic(_ a: NoteItem, _ b: NoteItem, names: [String]) -> Bool {
        let x = content(a.about, names: names), y = content(b.about, names: names), p = content(a.text, names: names), q = content(b.text, names: names)
        let shared = Double(p.intersection(q).count), overall = shared / Double(max(1, p.union(q).count))
        if !x.isEmpty, x == y { return p.isEmpty || q.isEmpty || shared / Double(min(p.count, q.count)) >= 0.5 }
        // Labels that only overlap ("testing target", "testing") need more proof: merging two tasks loses one of them.
        if !x.isDisjoint(with: y), x.isSubset(of: y) || y.isSubset(of: x) { return overall >= 0.5 }
        return min(p.count, q.count) >= 2 && overall >= 0.8
    }

    private static let plain = Set("""
        the a an is was are were be been to of for in on at by with and or per from it its this that will would should needs need has have had get got do does done up as then but next someone
        idea there about question question proposed final finalized finalised finalize set decided agreed changed change update updated moved move conduct handle complete create created creation make made build
        prepare execution take finish hold new mera meri mere main mein hai ho hain ki ka ke ko se aur bhi toh to kar karna denge
        है हैं हो हूं हूँ था थी थे का की के को से में मैं पे पर तक और या भी ही तो ये यह वो वह इस उस कि जो एक दो कोई किसी कौन क्या कितना कितने कब कैसे क्यों मेरा मेरी मेरे तुम आप हम सब अभी आज पहले बाद साथ लिए नहीं ना मत
        कर करना करने करनी करो करें करते करता करती कर दो देना देने दें दे दिया दूंगा दूंगी देते देगा देगी लेना लें ले लो लूंगा लूंगी लेता लेती लोगे लोगी दोगे दोगी रखना रखें रखते रखो करवा बना बनाना बनवा होगा होगी हुआ हुई रहेगा रहा रही रहे पड़ेगा चाहिए
        हां ठीक अच्छा सुनो यार देखो चलो बस सही पक्का तय फाइनल final डन आइडिया ओके okay ok haan theek accha acha suno yaar toh dein do de dunga dungi lunga lungi loge logi doge dogi chahiye koi kisi kya kitna abhi tak tum aap hum bhi hi nahi
        rakhein rakhte rakhna lein karein karte karta karti leti leta hoon hun dega degi hoga pehle saath liye please sure yes no we you they he she them our your my me us who what when how much let lets ll can could may might i so go going
        """.split(whereSeparator: \.isWhitespace).map { stem(String($0)) })
    private static func stem(_ w: String) -> String {
        var s = Normalizer.phonetic(w)                      // by sound first, so testing = टेस्टिंग
        for end in ["ing", "ion", "ed", "es", "s", "e"] where s.hasSuffix(end) && s.count - end.count >= 3 { s.removeLast(end.count); break }
        return s
    }
    /// The words that say what a sentence is about: no numbers, days, names or filler.
    static func content(_ s: String, names: [String]) -> Set<String> {
        let t = Normalizer.tokens(s), counted = Set(Normalizer.numbers(t).flatMap(\.range))
        return Set(t.enumerated().compactMap { i, w in
            let keep = !counted.contains(i) && Normalizer.month(w) == nil && Normalizer.weekday(w) == nil && Normalizer.offsets[w] == nil && NameMatcher.match(w, in: names) == nil && w.count > 1
            let s = stem(w)
            return keep && (w == "app" || !plain.contains(s)) ? s : nil        // "app" sounds like आप (you)
        })
    }

    /// The old value, for "changed from 15 March" or "changed from Rahul, Wednesday".
    private func difference(_ old: NoteItem, _ new: NoteItem) -> String? {
        var parts: [String] = []
        if old.kind == .action {
            if old.owner != new.owner, old.owner != .open, new.owner != .open { parts.append(name(old.owner)) }
            if let was = old.due, let now = new.due, was.date != now.date || (was.date == nil && was.spoken != now.spoken) { parts.append(label(facts(was.spoken)) ?? was.spoken) }
            else if !parts.isEmpty, let was = old.due, new.due == nil { parts.append(label(facts(was.spoken)) ?? was.spoken) }
        } else {
            let was = facts(old.text).filter { if case .person = $0 { false } else { true } }, gone = was.subtracting(facts(new.text))
            // "15 March is Holi, launch on 22 March" still contains the old date, so nothing is "gone" from it.
            let now = facts(new.text), isDate = was.contains { if case .month = $0 { true } else { false } }
            if gone.isEmpty, isDate, now.isStrictSuperset(of: was) { parts.append(label(was) ?? "") }
            if !gone.isEmpty, !facts(new.text).isEmpty { parts.append(label(gone.union(was.filter { if case .month = $0 { true } else { false } })) ?? "") }
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
    private func label(_ f: Set<Fact>) -> String? {
        func order(_ x: Fact) -> Int { switch x { case .weekday: 0; case .number: 1; case .month: 2; case .dayOffset: 3; case .person: 4 } }
        let s = f.sorted { order($0) < order($1) }.map(NameFixer.label).joined(separator: " ")
        return s.isEmpty ? nil : s
    }
    private func name(_ o: Owner) -> String {
        switch o { case .speaker(let id): speakers.first { $0.id == id }?.name ?? "Speaker \(id + 1)"; case .person(let n): n; case .open: "Open" }
    }

    // MARK: The user's edits

    /// After notes are rewritten: ticks, chosen owners, corrected dates and cleared Checks carry over, and an edited item is never lost.
    public static func keepingEdits(from old: [NoteItem], in new: [NoteItem], names: [String] = []) -> [NoteItem] {
        var left = old
        var out = new.map { n -> NoteItem in
            guard let i = left.firstIndex(where: { $0.kind == n.kind && $0.line == n.line && sameTopic($0, n, names: names) })
                ?? left.firstIndex(where: { $0.kind == n.kind && sameTopic($0, n, names: names) }) else { return n }
            let o = left.remove(at: i), unchanged = (o.textSetByUser || o.text == n.text) && o.due?.spoken == n.due?.spoken
            return NoteItem(id: o.id, kind: n.kind, about: n.about, text: o.textSetByUser ? o.text : n.text, owner: o.ownerSetByUser ? o.owner : n.owner, ownerSetByUser: o.ownerSetByUser,
                            due: unchanged ? o.due : n.due, quote: n.quote, line: n.line, time: n.time, changedFrom: n.changedFrom,
                            needsCheck: unchanged ? o.needsCheck : n.needsCheck, isDone: o.isDone, textSetByUser: o.textSetByUser, isRemoved: o.isRemoved)
        }
        for var o in left where o.isDone || o.ownerSetByUser || o.textSetByUser || o.isRemoved {
            if !o.textSetByUser { o.needsCheck = true }     // the user's own words need no check
            out.append(o)
        }
        return out.sorted { $0.time < $1.time }
    }
}
