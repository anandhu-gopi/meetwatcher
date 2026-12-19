import Foundation

/// Finds tasks, decisions and dropped ideas with plain code, for phones too small for a good notes model.
/// It only proposes: everything still goes through `NoteChecker`.
public struct NoteFinder: Sendable {
    private let lines: [TranscriptLine], speakers: [Speaker], names: [String]
    private let words: [[String]], plain: [String]       // plain = the same words in one string, with a space at each end

    public init(lines: [TranscriptLine], speakers: [Speaker], names: [String] = []) {
        // One sentence at a time: "22 March final. Testing main karungi." holds a decision and a task.
        self.lines = lines.flatMap { line in
            Self.sentences(line.text).map { var part = line; part.text = $0; return part }
        }
        self.speakers = speakers
        let real = speakers.map(\.name).filter { $0 != "You" && !$0.hasPrefix("Speaker ") }
        self.names = real + names.filter { !real.contains($0) }
        words = self.lines.map { Normalizer.tokens($0.text) }
        plain = words.map { " " + $0.joined(separator: " ") + " " }
    }

    /// "Should we hire an intern?", "don't know, have to think": nobody took this on yet.
    static func isOpen(_ s: String) -> Bool {
        let t = " " + Normalizer.tokens(s).joined(separator: " ") + " "
        return (unsure + shouldWe).contains { t.contains($0) }
    }
    private static let shouldWe = cues("चाहिए क्या,chahiye kya,should we,shall we")

    static func sentences(_ s: String) -> [String] {
        var out = [""]
        let all = s.split(separator: " "), plain = all.map { Normalizer.tokens(String($0)).joined(separator: " ") }
        for (i, w) in all.enumerated() {
            // People talk in one long breath: "…, and Akash said X, so we need to look into that" is three thoughts.
            let sofar = Normalizer.tokens(out[out.count - 1])
            if joins.contains(plain[i]) {
                let comma = out[out.count - 1].last == ",", ifSo = !conditions.isDisjoint(with: sofar)      // "if it is ready, then we should launch" stays whole
                // Apple's English has no commas, so there a new thought is "and" + somebody + a verb: "and then we need", "and Akash was".
                let next = plain[(i + 1)...].drop { joins.contains($0) || hesitation.contains($0) }.prefix(3).dropFirst()
                if comma ? !(ifSo && ["then", "तो"].contains(plain[i])) : (!ifSo && !verbs.isDisjoint(with: sofar) && !verbs.isDisjoint(with: next)) { out.append("") }
            }
            out[out.count - 1] += (out[out.count - 1].isEmpty ? "" : " ") + w
            if let end = w.last, ".।?!".contains(end) { out.append("") }
        }
        return out.filter { !$0.isEmpty }
    }
    private static let joins: Set<String> = ["so", "and", "but", "then", "तो", "और", "लेकिन", "सो", "एंड", "बट"]
    private static let verbs: Set<String> = ["is", "are", "was", "were", "will", "has", "have", "need", "should", "must", "said"]
    private static let conditions: Set<String> = ["if", "when", "अगर", "जब"]
    private static let hesitation: Set<String> = ["um", "uh", "hmm"]
    private static func cues(_ s: String) -> [String] { s.split(separator: ",").map { " " + Normalizer.tokens(String($0)).joined(separator: " ") + " " } }
    private static let drop = cues("छोड़ो,छोड़ दो,छोड़ देते,रहने दो,रहने देते,अभी नहीं करते,नहीं करेंगे,नहीं कर रहे,स्किप,ड्रॉप,skip,drop it,drop this,chhodo,chodo,chhod do,rehne do,rahne do,rehne dete,abhi nahi karte,nahi karenge,not now,let's not")
    private static let unsure = cues("पता नहीं,सोचना पड़ेगा,सोचते हैं,देखते हैं,बाद में देखते,पूछना पड़ेगा,pata nahi,sochna padega,sochte hain,dekhte hain,not sure,let me think,think about it")
    private static let agree = cues("हां,ठीक है,okay,ok,done,डन,ओके,सही है,पक्का,haan,theek hai,thik hai,sahi hai,yes,agreed,perfect")
    private static let settle = cues("final,फाइनल,finalize,done,डन,तय,पक्का,confirm,confirmed,कन्फर्म,fixed,locked,agreed,कर देते हैं,कर दो,रखते हैं,रख देते हैं,kar dete hain,kar do,rakhte hain,pakka,let's do,let's keep,we will")
    private static let settleDay = cues("करते हैं,karte hain,होगा,hoga,is on,is scheduled,will happen,scheduled for,scheduled on")       // "they work here five years" uses these too, so they need a day
    private static let propose = cues("कर दें,कर लें,करें,रखें,करा लें,बनवा लें,ले लें,kar dein,kar lein,karein,rakhein,le lein,बनवा लें,चाहिए क्या,chahiye kya,should we,shall we,what if,एक idea,एक आइडिया,ek idea")
    private static let request = cues("कर लोगे,कर लोगी,कर दोगे,कर दोगी,दे दोगे,दे दोगी,ले लोगे,ले लोगी,कर देना,कर लेना,दे देना,भेज देना,बना देना,कर दो,देख लो,देख लेना,kar loge,kar logi,kar doge,kar dogi,de doge,de dogi,kar dena,kar lena,de dena,bhej dena,bana dena,dekh lena,can you,could you,will you,please")
    private static let anyone = cues("कोई,किसी,किसी को,कौन,koi,kisi,kaun,someone,somebody,who will,who can")
    private static let asking = cues("क्या,कितना,कितने,कब,कैसे,क्यों,kya,kitna,kitne,kab,kaise,kyun,how much,when,why,what")
    private static let weMust = cues("we need to,you need to,we have to,we ve got to,we should,we must,needs to be,need to be done,we ll need to,we will need to,let s make sure,don t forget to,वी नीड टू,वी हैव टू,वी शुड,वी मस्ट")
    private static let iMust = cues("i need to,i have to,i ve got to,i should,आई नीड टू,आई हैव टू,मुझे करना है,mujhe karna hai")
    private static let pointsBack = cues("that,it,this,them,those,उसको,उसे,इसको,इसे,उस पर,इस पर")
    private static let we = cues("हमें,हमको,हमे,हम लोगों को,humein,hamein,hume,humko")
    private static let no = cues("नहीं,मत,ना,nahi,nahin,not,no,won't,can't"), ifWhen = cues("अगर,जब,agar,jab,if,when")
    private static let talk = cues("बोलूंगा,बोलूंगी,कहूंगा,कहूंगी,चाहूंगा,चाहूंगी,बताऊंगा,bolunga,bolungi,kahunga,chahunga,chahungi,batata hoon,bata raha hoon,i will say,i'll say")

    private func has(_ i: Int, _ c: [String]) -> Bool { c.contains { plain[i].contains($0) } }
    private func topic(_ i: Int) -> [String] {
        let keep = NoteChecker.content(lines[i].text, names: names)
        var seen = Set<String>()
        return words[i].filter { !Self.filler.contains($0) && !NoteChecker.content($0, names: names).isDisjoint(with: keep) && seen.insert($0).inserted }
    }
    /// The last thing the same person said with a topic of its own, even if the speech model put a line break in between.
    private func said(before i: Int) -> Int? {
        for j in stride(from: i - 1, through: max(0, i - 3), by: -1) {
            guard lines[j].id == lines[i].id || (lines[j].speaker == lines[i].speaker && lines[i].start - lines[j].end <= 2) else { return nil }
            if !topic(j).isEmpty { return j }
        }
        return nil
    }
    /// "Uh and then uh we need to prepare" starts at "we need to".
    private func fromNeed(_ s: String) -> String {
        s.range(of: "\\b(we|i)([’']ve| have| ll|[’']ll|)? ?(need|have|got|should|must)\\b.*", options: [.regularExpression, .caseInsensitive]).map { String(s[$0]) } ?? s
    }
    /// A promise about the future. "मैं समझता हूं" (I understand) has the same ending as "मैं करता हूं", so only do/give/take count here.
    private func promises(_ i: Int) -> Bool {
        guard NoteChecker.promises(lines[i].text), !has(i, Self.talk), !has(i, Self.ifWhen) else { return false }
        return plain[i].range(of: "(ूं|ुं|उं|ऊं)ग[ाी] |(?:un|oon)g[ai] |(कर|दे|ले) (देता|देती|लेता|लेती) हूं | (leta|leti|deta|deti) (hoon|hun|hu) |i will|i ll|let me|आ[इई] ?विल", options: .regularExpression) != nil
    }

    public func find() -> [RawItem] {
        var out: [RawItem] = [], closed = Set<Int>()
        func add(_ t: NoteItem.Kind, about: [String], line i: Int, owner: String? = nil, due: String? = nil, text: String? = nil) {
            // "Contract sign karwa loongi. Agle shukravaar tak": the speech model puts full stops inside one thought.
            let later = t == .action && due == nil ? dateAlone(after: i) : nil
            out.append(RawItem(t: t, about: about.prefix(3).joined(separator: " "), text: text ?? title(i), owner: owner, due: due ?? later,
                               q: later == nil ? lines[i].text : lines[i].text + " " + lines[i + 1].text, ts: lines[i].start.clock))
        }
        func speaker(_ i: Int) -> String? { lines[i].speaker.flatMap { id in speakers.first { $0.id == id }?.name } }

        for i in lines.indices where !closed.contains(i) {
            let about = topic(i), next = (i + 1)..<min(lines.count, i + 5)
            if has(i, Self.drop) {
                // "Haan chhodo" alone points back at the last idea.
                // With a topic of its own, it must be one that came up before: "chhodo, tell me about your hair" drops nothing.
                let idea = (max(0, i - 4)..<i).last { has($0, Self.propose) && !topic($0).isEmpty }
                let known = !about.isEmpty && (idea != nil || out.contains { !Set($0.about.split(separator: " ").map(String.init)).isDisjoint(with: about) })
                if let source = known ? i : about.isEmpty ? idea : nil { add(.dropped, about: topic(source), line: i, text: topic(source).prefix(3).joined(separator: " ")) }
            } else if about.isEmpty {
                // "Theek hai, 22 March final" settles the last date, if it says a new one.
                if settled(i), !has(i, Self.asking), days(lines[i].text), let last = out.last(where: { $0.t == .decision && days($0.q) }), dayFacts(last.q) != dayFacts(lines[i].text) {
                    add(.decision, about: last.about.split(separator: " ").map(String.init), line: i, text: last.about + ": " + title(i))
                }
            } else if promises(i) {
                add(.action, about: about, line: i, owner: speaker(i), due: due(i))
            } else if has(i, Self.request), let who = person(i) {
                add(.action, about: about, line: i, owner: who, due: due(i))
            } else if has(i, Self.propose) {
                if let end = next.first(where: { has($0, Self.drop) }) { add(.dropped, about: about, line: end, text: about.prefix(3).joined(separator: " ")); closed.insert(end) }
                else if next.prefix(3).contains(where: { has($0, Self.unsure) }) { add(.question, about: about, line: i) }
                else if let yes = next.prefix(3).first(where: { has($0, Self.agree) && lines[$0].speaker != lines[i].speaker }), hasDetail(i) { add(.decision, about: about, line: i); closed.insert(yes) }
            } else if !has(i, Self.asking) || has(i, Self.anyone), needed(i) {
                // "Koi bana dega": nobody, unless the next person takes it in a short answer.
                let taker = next.prefix(2).first { topic($0).isEmpty && promises($0) }
                add(.action, about: about, line: i, owner: taker.flatMap(speaker), due: due(i) ?? taker.flatMap(due))
            } else if has(i, Self.iMust), !has(i, Self.ifWhen), !has(i, Self.no) {
                add(.action, about: about, line: i, owner: speaker(i), due: due(i))
            } else if !has(i, Self.ifWhen), !has(i, Self.no), has(i, Self.weMust) || plain[i].range(of: "^ ((hello|hi|hey|yeah|okay|ok|um|uh|and|so|then) )*need to ", options: .regularExpression) != nil || (has(i, Self.we) && mustDo(i)) {
                // "…, so we need to look into that": the part before says what "that" is.
                if has(i, Self.pointsBack), let from = said(before: i) {
                    let both = lines[from...i].map(\.text).joined(separator: " ")
                    out.append(RawItem(t: .action, about: topic(from).prefix(3).joined(separator: " "), text: title(both), owner: nil, due: due(i) ?? due(from), q: both, ts: lines[from].start.clock))
                } else { add(.action, about: about, line: i, due: due(i), text: title(fromNeed(lines[i].text))) }
            } else if settled(i), hasDetail(i), !has(i, Self.asking) {
                // "Holi is close, launch on 22 March" is about the earlier "launch", so it takes that label and replaces it.
                let earlier = out.last { $0.t == .decision && days($0.q) && days(lines[i].text) && !Set($0.about.split(separator: " ").map(String.init)).isDisjoint(with: about) }
                add(.decision, about: earlier.map { $0.about.split(separator: " ").map(String.init) } ?? about, line: i)
            }
        }
        return out
    }

    private func days(_ s: String) -> Bool { dayFacts(s).contains { switch $0 { case .month, .weekday: true; default: false } } }
    private func dayFacts(_ s: String) -> Set<Fact> { Normalizer.facts(s, liberal: false) }
    /// A settling word that is not itself refused: "nahi hoga" settles nothing, "ready nahi hai, 22 March kar dete hain" does.
    private func settled(_ i: Int) -> Bool {
        (Self.settle + (days(lines[i].text) ? Self.settleDay : [])).contains { cue in plain[i].contains(cue) && !Self.no.contains { plain[i].contains($0 + cue.dropFirst()) } }
    }
    private func mustDo(_ i: Int) -> Bool {
        plain[i].range(of: "[\\p{L}\\p{M}]+(ना|नी|ने) (है|हैं|होगा|पडेगा) | \\p{L}+(na|ni|ne) (hai|hain|hoga|padega) ", options: .regularExpression) != nil
    }
    private func needed(_ i: Int) -> Bool {
        if has(i, Self.no) || has(i, Self.ifWhen) { return false }       // "koi farak nahi" means "no difference", not "somebody"
        let mustDo = plain[i].range(of: "[\\p{L}\\p{M}]+(ना|नी|ने) (है|हैं|होगा|पडेगा) | \\p{L}+(na|ni|ne) (hai|hain|hoga|padega) ", options: .regularExpression) != nil
        return (has(i, Self.anyone) && (mustDo || plain[i].range(of: "([ेए]ग[ाी]|ega|egi|लेना|लो) |चाहिए|chahiye|who |someone", options: .regularExpression) != nil))
            || ((plain[i].contains(" भी ") || plain[i].contains(" bhi ")) && (mustDo || plain[i].contains(" चाहिए ") || plain[i].contains(" chahiye ")))
    }
    private func person(_ i: Int) -> String? { words[i].lazy.compactMap { NameMatcher.match($0, in: speakers.map(\.name)) }.first }
    private func hasDetail(_ i: Int) -> Bool {
        Normalizer.facts(lines[i].text, names: [], liberal: false).contains { if case .dayOffset = $0 { false } else { true } }
    }

    /// The date words as spoken: "अगले शुक्रवार तक".
    private func due(_ i: Int) -> String? {
        let t = words[i], nums = Normalizer.numbers(t).filter { n in
            let after = n.range.upperBound < t.count ? t[n.range.upperBound] : "", before = n.range.lowerBound > 0 ? t[n.range.lowerBound - 1] : ""
            return Normalizer.month(after) != nil || Normalizer.month(before) != nil || Self.dayUnits.contains(after)
        }
        var mark = Set(t.indices.filter { k in
            let besideNumber = nums.contains { $0.range.upperBound == k || $0.range.lowerBound == k + 1 }
            return Normalizer.weekday(t[k]) != nil || Normalizer.offsets[t[k]] != nil || (besideNumber && (Normalizer.month(t[k]) != nil || Self.dayUnits.contains(t[k])))
        })
        for n in nums { mark.formUnion(n.range) }
        for k in t.indices where Self.period.contains(t[k]) && k > 0 && Self.nearPeriod.contains(t[k - 1]) { mark.insert(k) }
        guard let first = mark.min(), let last = mark.max(), last - first < 6 else { return nil }
        let from = first > 0 && Self.nearPeriod.contains(t[first - 1]) ? first - 1 : first
        var to = last
        while to + 1 < t.count, Self.until.contains(t[to + 1]) { to += 1 }
        return t[from...to].joined(separator: " ")
    }
    /// The same person's next sentence, if it is nothing but a date.
    private func dateAlone(after i: Int) -> String? {
        guard i + 1 < lines.count, lines[i + 1].id == lines[i].id || (lines[i].speaker != nil && lines[i + 1].speaker == lines[i].speaker),
              let date = due(i + 1), words[i + 1].count <= date.split(separator: " ").count + 1 else { return nil }
        return date
    }
    private static func set(_ s: String) -> Set<String> { Set(s.split(separator: " ").map { Normalizer.fold(String($0)) }) }
    private static let dayUnits = set("दिन din days हफ्ते hafte weeks तारीख tarikh tareekh डेज"), period = set("week वीक हफ्ते hafte month मंथ महीने mahine")
    private static let nearPeriod = set("next this अगले agle अगली इस is नेक्स्ट दिस"), until = set("तक tak के ke अंत end एंड को ko")
    private static let filler = set("hello hi hey yeah as well also हां haan okay ok ओके अच्छा accha acha सुनो suno sun यार yaar अरे देखो dekho तो toh perfect done डन ठीक theek चलो chalo है hai एक ek minute मिनट और aur हम्म hmm हर har अगले agle")

    /// The spoken line without its "haan", "okay", "accha suno".
    private func title(_ i: Int) -> String { title(lines[i].text) }
    private func title(_ s: String) -> String {
        let w = s.split(separator: " ").map(String.init).filter { !Self.hesitation.contains(Normalizer.tokens($0).joined()) }
        let rest = w.drop { Self.filler.contains(Normalizer.tokens($0).joined()) || Self.joins.contains($0.lowercased()) }
        let t = NameFixer.display((rest.isEmpty ? w[...] : rest).joined(separator: " "), names: names)
        return t.prefix(1).uppercased() + t.dropFirst().reversed().drop { $0 == "," || $0 == " " }.reversed()
    }
}
