import Foundation

/// A word the speech model probably got wrong, or wrote in Hindi letters. Only a suggestion: nothing changes until the user accepts it.
public struct WordFix: Codable, Sendable, Identifiable, Equatable {
    public let heard: String                    // "लैंडिंग पेज", as it stands in the transcript
    public let right: String                    // "landing page"
    public let isName: Bool
    public let lines: [TranscriptLine.ID]       // every line it is in: one Accept fixes them all
    /// The same for the same mistake in every meeting, so a choice can be remembered.
    public var id: String { Normalizer.fold(heard).lowercased() + "→" + right.lowercased() }

    /// The line with the correction made. Pass it to the engine's `edit`.
    public func text(in line: TranscriptLine) -> String {
        var words = line.text.split(separator: " ").map(String.init)
        let want = WordFixer.cores(heard.split(separator: " ").map(String.init))
        var i = 0
        while i + want.count <= words.count {
            let part = Array(words[i..<i + want.count])
            if WordFixer.cores(part) == want, WordFixer.isOnePiece(part) {
                let first = words[i], last = part.last!
                let before = first.prefix { !WordFixer.isLetter($0) }, after = String(last.reversed().prefix { !WordFixer.isLetter($0) }.reversed())
                words.replaceSubrange(i..<i + want.count, with: [before + right + after])
            }
            i += 1
        }
        return words.joined(separator: " ")
    }
}

extension Meeting {
    /// `names` are the ones typed at the start. Choices made before come back as `WordFix.id`: accepted ones are offered first, rejected ones never again.
    public func wordFixes(names: [String], accepted: Set<String> = [], rejected: Set<String> = []) -> [WordFix] {
        let known = names + speakers.map(\.name).filter { $0 != "You" && !$0.hasPrefix("Speaker ") && !names.contains($0) }
        return WordFixer.fixes(in: lines, names: known).filter { !rejected.contains($0.id) }
            .enumerated().sorted { a, b in
                func rank(_ f: WordFix) -> (Int, Int, Int) { (accepted.contains(f.id) ? 0 : 1, f.isName ? 0 : 1, -f.lines.count) }
                return rank(a.element) == rank(b.element) ? a.offset < b.offset : rank(a.element) < rank(b.element)
            }.map(\.element)
    }
}

enum WordFixer {
    static func isLetter(_ c: Character) -> Bool { c.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) || $0.properties.generalCategory == .nonspacingMark || $0.properties.generalCategory == .spacingMark } }
    static func core(_ w: String) -> String { String(w.drop { !isLetter($0) }.reversed().drop { !isLetter($0) }.reversed()) }
    static func cores(_ w: [String]) -> [String] { w.map { Normalizer.fold(core($0)).lowercased() } }
    /// No comma or full stop between the words.
    static func isOnePiece(_ w: [String]) -> Bool { w.dropLast().allSatisfy { $0.last.map(isLetter) == true } && w.dropFirst().allSatisfy { $0.first.map(isLetter) == true } }
    private static func isHindi(_ s: String) -> Bool { s.unicodeScalars.contains { (0x900..<0x980).contains($0.value) } }

    static func fixes(in lines: [TranscriptLine], names: [String]) -> [WordFix] {
        var found: [(heard: String, right: String, isName: Bool, lines: [TranscriptLine.ID])] = [], seen: [String: String?] = [:]     // people repeat themselves
        for line in lines {
            let words = line.text.split(separator: " ").map(String.init), plain = words.map(core), hindi = plain.map(isHindi)
            var i = 0
            while i < words.count {
                var step = 1
                for size in stride(from: min(4, words.count - i), through: 1, by: -1) {      // the longest first: "landing page" before "page"
                    let range = i..<i + size
                    guard size == 1 || hindi[range].allSatisfy({ $0 }), !plain[range].contains(""), isOnePiece(Array(words[range])) else { continue }
                    let heard = plain[range].joined(separator: " ")
                    var term: String?
                    if hindi[i] { if let known = seen[heard] { term = known } else { term = Self.term(heard, words: size); seen[heard] = .some(term) } }
                    let name = size == 1 && term == nil ? name(heard, opens: i == 0, names) : nil
                    guard let right = term ?? name else { continue }
                    if let k = found.firstIndex(where: { $0.heard == heard && $0.right == right }) {
                        if found[k].lines.last != line.id { found[k].lines.append(line.id) }
                    } else { found.append((heard, right, name != nil, [line.id])) }
                    step = size
                    break
                }
                i += step
            }
        }
        return found.map { WordFix(heard: $0.heard, right: $0.right, isName: $0.isName, lines: $0.lines) }
    }

    // MARK: Meeting words

    private struct Term { let right: String, letters: String, bones: String; let words: Int }
    private static let terms: [Term] = table.split(whereSeparator: { $0 == "," || $0 == "\n" }).map { pair in
        let p = pair.split(separator: "=").map { $0.trimmingCharacters(in: .whitespaces) }, l = letters(p[1])
        return Term(right: p[0], letters: l, bones: bones(l), words: p[1].split(separator: " ").count)
    }
    /// A nasal is written as a dot or as a letter, and Hindi has no fixed spelling for "website" or "video".
    private static func letters(_ s: String) -> String { Normalizer.fold(s).replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "न्", with: "ं").replacingOccurrences(of: "म्", with: "ं") }
    /// Only the consonants: "लंडिंग" and "लैंडिंग" are one word spelled twice, "ट्रेडिंग" and "ट्रेनिंग" are two words.
    private static func bones(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { (0x0915...0x0939).contains($0.value) || (0x0958...0x095F).contains($0.value) || $0.value == 0x0902 })) }

    private static func term(_ heard: String, words: Int) -> String? {
        let l = letters(heard), size = l.count
        // "पी पी टी" is PPT, but "बुक एंड" is not "backend": only short forms may be cut into pieces.
        if let same = terms.first(where: { $0.letters == l && ($0.words == words || $0.right == $0.right.uppercased()) }) { return same.right }
        let b = bones(l)
        return terms.compactMap { t -> (String, Double)? in
            guard t.words == words, t.words > 1 || (t.bones == b && b.unicodeScalars.count >= 3), abs(t.letters.count - size) * 5 <= max(t.letters.count, size) * 2 else { return nil }
            let alike = Normalizer.similarity(t.letters, l)
            return alike >= (t.words > 1 ? 0.8 : 0.6) ? (t.right, alike) : nil       // two words are proof enough: "रेथरल प्रोग्राम"
        }.max { $0.1 < $1.1 }?.0
    }

    // MARK: Names

    /// For English text, where only a capital shows that a word is a name. Names in Hindi letters are fixed without asking (NameFixer).
    private static func name(_ heard: String, opens: Bool, _ names: [String]) -> String? {
        let s = Normalizer.phonetic(heard)
        guard s.count >= 3, !isHindi(heard), heard.first?.isUppercase == true, heard != heard.uppercased(),
              NameMatcher.match(heard, in: names) == nil, Normalizer.facts(heard, liberal: false).isEmpty else { return nil }
        return names.compactMap { $0.split(separator: " ").first.map(String.init) }.map { ($0, Normalizer.similarity(Normalizer.phonetic($0), s)) }
            .filter { $0.1 >= (opens ? 0.75 : 0.65) }.max { $0.1 < $1.1 }?.0       // every line starts with a capital
    }

    /// English words people use in Indian meetings, and how they are spelled when the speech model writes them in Hindi letters.
    private static let table = """
        launch=लॉन्च,landing page=लैंडिंग पेज,page=पेज,website=वेबसाइट,app=ऐप,feature=फीचर,demo=डेमो,design=डिजाइन,prototype=प्रोटोटाइप,version=वर्जन,release=रिलीज,update=अपडेट,bug=बग,testing=टेस्टिंग,beta testing=बीटा टेस्टिंग,test=टेस्ट
        production=प्रोडक्शन,server=सर्वर,database=डेटाबेस,backend=बैकएंड,frontend=फ्रंटएंड,code=कोड,deploy=डिप्लॉय,deployment=डिप्लॉयमेंट,security=सिक्योरिटी,vulnerability=वल्नरेबिलिटी,integration=इंटीग्रेशन,dashboard=डैशबोर्ड,software=सॉफ्टवेयर,engineering=इंजीनियरिंग,engineer=इंजीनियर,developer=डेवलपर
        budget=बजट,cost=कॉस्ट,price=प्राइस,pricing=प्राइसिंग,payment=पेमेंट,invoice=इनवॉइस,discount=डिस्काउंट,revenue=रेवेन्यू,sales=सेल्स,profit=प्रॉफिट,target=टारगेट,growth=ग्रोथ,quarter=क्वार्टर,investor=इन्वेस्टर,investors=इन्वेस्टर्स,funding=फंडिंग,investment=इन्वेस्टमेंट
        marketing=मार्केटिंग,campaign=कैंपेन,ads=एड्स,advertising=एडवरटाइजिंग,social media=सोशल मीडिया,Instagram=इंस्टाग्राम,YouTube=यूट्यूब,WhatsApp=व्हाट्सएप,brand=ब्रांड,branding=ब्रांडिंग,content=कंटेंट,video=वीडियो,poster=पोस्टर,referral=रेफरल,referral program=रेफरल प्रोग्राम,program=प्रोग्राम
        meeting=मीटिंग,agenda=एजेंडा,schedule=शेड्यूल,deadline=डेडलाइन,timeline=टाइमलाइन,plan=प्लान,planning=प्लानिंग,project=प्रोजेक्ट,task=टास्क,follow up=फॉलो अप,feedback=फीडबैक,customer=कस्टमर,customers=कस्टमर्स,client=क्लाइंट,vendor=वेंडर,vendors=वेंडर्स,contract=कॉन्ट्रैक्ट,partner=पार्टनर,partnership=पार्टनरशिप
        manager=मैनेजर,team=टीम,intern=इंटर्न,hiring=हायरिंग,interview=इंटरव्यू,salary=सैलरी,office=ऑफिस,department=डिपार्टमेंट,company=कंपनी,companies=कंपनीज,startup=स्टार्टअप,business=बिजनेस,product=प्रोडक्ट,user=यूजर,users=यूजर्स,account=अकाउंट,finance=फाइनेंस,legal=लीगल,legal team=लीगल टीम,operations=ऑपरेशंस,logistics=लॉजिस्टिक्स,delivery=डिलीवरी,order=ऑर्डर,stock=स्टॉक,store=स्टोर,support=सपोर्ट
        report=रिपोर्ट,document=डॉक्यूमेंट,presentation=प्रेजेंटेशन,deck=डेक,pitch deck=पिच डेक,slide=स्लाइड,slides=स्लाइड्स,email=ईमेल,link=लिंक,file=फाइल,sheet=शीट,data=डेटा,analysis=एनालिसिस,research=रिसर्च,survey=सर्वे,review=रिव्यू,approval=अप्रूवल,approve=अप्रूव,final=फाइनल,finalize=फाइनलाइज,confirm=कन्फर्म,priority=प्रायोरिटी,issue=इशू,problem=प्रॉब्लम,solution=सॉल्यूशन,strategy=स्ट्रैटेजी,process=प्रोसेस,training=ट्रेनिंग,event=इवेंट,option=ऑप्शन,start=स्टार्ट,complete=कंप्लीट,ready=रेडी,prepare=प्रिपेयर
        API=एपीआई,PPT=पीपीटी,UI=यूआई,UX=यूएक्स,AI=एआई,UPI=यूपीआई,KPI=केपीआई,HR=एचआर,CEO=सीईओ,CTO=सीटीओ,PDF=पीडीएफ,MVP=एमवीपी,QA=क्यूए,SEO=एसईओ,ROI=आरओआई
        """
}
