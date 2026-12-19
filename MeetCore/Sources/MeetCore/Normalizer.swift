import Foundation

/// A detail that must really have been said: a number, month, day or name, whatever its spelling or script.
public enum Fact: Hashable, Sendable {
    case number(Double)
    case month(Int)          // 1...12
    case weekday(Int)        // 1 = Sunday, as in Calendar
    case dayOffset(Int)      // today = 0, kal = 1, parso = 2
    case person(String)
}

/// Turns Hindi, English and Hinglish text into one comparable form.
public enum Normalizer {
    /// Lowercase; ignores nukta and chandrabindu (हज़ार = हजार, लूँगी = लूंगी); पन्द्रह = पंद्रह.
    public static func fold(_ s: String) -> String {
        var u: [Unicode.Scalar] = []
        for c in s.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars {
            switch c.value {
            case 0x093C, 0x200B...0x200D, 0xFEFF: continue
            case 0x0901: u.append("\u{0902}")
            case 0x0966...0x096F: u.append(Unicode.Scalar(c.value - 0x0966 + 0x30)!)
            default: u.append(c)
            }
        }
        var out = String.UnicodeScalarView(), i = 0
        while i < u.count {
            if u[i] == "न", i + 2 < u.count, u[i + 1].value == 0x094D, (0x0915...0x0939).contains(u[i + 2].value) { out.append("\u{0902}"); i += 2 }
            else { out.append(u[i]); i += 1 }
        }
        return String(out)
    }

    /// Words and numbers. "2,50,000" and "22nd" each become one number.
    public static func tokens(_ s: String) -> [String] {
        let u = Array(fold(s).unicodeScalars)
        func digit(_ i: Int) -> Bool { i < u.count && (0x30...0x39).contains(u[i].value) }
        func letter(_ i: Int) -> Bool {
            guard i < u.count else { return false }
            if u[i].isASCII { return (0x61...0x7A).contains(u[i].value) }
            switch u[i].properties.generalCategory {
            case .lowercaseLetter, .uppercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .nonspacingMark, .spacingMark, .enclosingMark: return true
            default: return false
            }
        }
        var out: [String] = [], i = 0
        while i < u.count {
            var t = String.UnicodeScalarView(), point = false
            if digit(i) {
                while digit(i) || (i < u.count && digit(i + 1) && (u[i] == "," || (u[i] == "." && !point))) {
                    if u[i] == "." { point = true }
                    if u[i] != "," { t.append(u[i]) }
                    i += 1
                }
                out.append(String(t))
                if i + 1 < u.count, !letter(i + 2), ["st", "nd", "rd", "th"].contains(String(String.UnicodeScalarView(u[i...(i + 1)]))) { i += 2 }
            } else if letter(i) {
                while letter(i) { t.append(u[i]); i += 1 }
                out.append(String(t))
                while digit(i) { i += 1 }                          // the 1 in "q1" is not a number
            } else { i += 1 }
        }
        return out
    }

    // MARK: Numbers

    struct Number { let value: Double; let range: Range<Int>; let clear: Bool }

    private static func table(_ s: String) -> [String: Double] {
        var d: [String: Double] = [:]
        for entry in s.split(whereSeparator: \.isWhitespace) {
            let p = entry.split(separator: "=")
            for w in p[1].split(separator: "/") { d[fold(String(w))] = Double(p[0])! }
        }
        return d
    }

    private static let hindi = table("""
        1=एक 2=दो 3=तीन 4=चार 5=पांच 6=छह/छः/छे 7=सात/सातवीं 8=आठ/आठवीं 9=नौ/नौवीं 10=दस/दसवीं 0=शून्य 11=ग्यारह/ग्यारा 12=बारह/बारा 13=तेरह 14=चौदह/चौदा 15=पंद्रह/पंद्रा/पंड्रा
        16=सोलह/सोला 17=सत्रह/सतरह/सत्रा 18=अठारह/अट्ठारह/अठारा 19=उन्नीस 20=बीस 21=इक्कीस 22=बाईस/बाइस 23=तेईस/तेइस 24=चौबीस 25=पच्चीस/पचीस 26=छब्बीस
        27=सत्ताईस/सत्ताइस 28=अट्ठाईस/अठाईस/अट्ठाइस 29=उनतीस/उन्तीस 30=तीस 31=इकतीस/इकत्तीस 32=बत्तीस 33=तैंतीस 34=चौंतीस 35=पैंतीस 36=छत्तीस 37=सैंतीस 38=अड़तीस
        39=उनतालीस/उनचालीस 40=चालीस 41=इकतालीस 42=बयालीस 43=तैंतालीस 44=चौवालीस/चवालीस 45=पैंतालीस 46=छियालीस 47=सैंतालीस 48=अड़तालीस 49=उनचास 50=पचास
        51=इक्यावन 52=बावन 53=तिरपन 54=चौवन 55=पचपन 56=छप्पन 57=सत्तावन 58=अट्ठावन/अठावन 59=उनसठ 60=साठ 61=इकसठ 62=बासठ 63=तिरसठ 64=चौंसठ 65=पैंसठ 66=छियासठ
        67=सड़सठ 68=अड़सठ 69=उनहत्तर 70=सत्तर 71=इकहत्तर 72=बहत्तर 73=तिहत्तर 74=चौहत्तर 75=पचहत्तर 76=छिहत्तर 77=सतहत्तर 78=अठहत्तर 79=उनासी/उन्यासी 80=अस्सी
        81=इक्यासी 82=बयासी 83=तिरासी 84=चौरासी 85=पचासी 86=छियासी 87=सत्तासी 88=अट्ठासी/अठासी 89=नवासी 90=नब्बे 91=इक्यानवे 92=बानवे 93=तिरानवे 94=चौरानवे
        95=पचानवे/पंचानवे 96=छियानवे 97=सत्तानवे 98=अट्ठानवे/अठानवे 99=निन्यानवे 1.5=डेढ़ 2.5=ढाई
        1=ek 2=do 3=teen 4=char/chaar 5=paanch/panch 6=chhe/chhah 7=saat 8=aath 9=nau 10=das 11=gyarah 12=barah 13=terah 14=chaudah 15=pandrah/pandra 16=solah
        17=satrah 18=atharah 19=unnis 20=bees 21=ikkees/ikkis 22=baees/bais 23=teis 24=chaubees/chaubis 25=pachees/pachis/pacchis 26=chhabbis 27=sattais 28=atthais
        30=tees 40=chalis/chaalees 50=pachas/pachaas 70=sattar 80=assi 90=nabbe 1.5=dedh 2.5=dhai
        """)
    private static let english = table("""
        1=one/first 2=two 3=three/third 4=four/fourth 5=five/fifth 6=six/sixth 7=seven/seventh 8=eight/eighth 9=nine/ninth 10=ten/tenth 11=eleven/eleventh
        12=twelve/twelfth 13=thirteen/thirteenth 14=fourteen/fourteenth 15=fifteen/fifteenth 16=sixteen/sixteenth 17=seventeen/seventeenth 18=eighteen/eighteenth
        19=nineteen/nineteenth 20=twenty/twentieth 30=thirty/thirtieth 40=forty 50=fifty 60=sixty 70=seventy 80=eighty 90=ninety
        0=ज़ीरो/zero 1=वन/फर्स्ट 2=टू 3=थ्री/थर्ड 4=फोर/फ़ोर/फोर्थ 5=फाइव/फाईव/फिफ्थ 6=सिक्स/सिक्स्थ 7=सेवन/सेवेन/सेवेंथ/सेवंथ 8=एट/एट्थ/एठ 9=नाइन/नाईन/नाइंथ 10=टेन/टेंथ
        11=इलेवन/इलेवेन/इलेवेंथ 12=ट्वेल्व/ट्वेल्थ 13=थर्टीन/थर्टीन्थ 14=फोर्टीन/फोर्टीन्थ 15=फिफ्टीन/फिफ्टीन्थ/फिफ्टींथ 16=सिक्सटीन/सिक्सटीन्थ 17=सेवेंटीन/सेवनटीन/सेवेंटीन्थ
        18=एटीन/एटीन्थ 19=नाइनटीन/नाइंटीन/नाइनटीन्थ 20=ट्वेंटी/ट्वेन्टी/ट्वेंटीथ 30=थर्टी/थर्टीथ 40=फोर्टी/फॉर्टी 50=फिफ्टी/फ़िफ़्टी 60=सिक्सटी/सिक्स्टी 70=सेवेंटी/सेवनटी 80=एटी/एट्टी 90=नाइंटी/नाइनटी
        """)
    private static let scales = table("""
        1000=हज़ार/हज़ारों/hazaar/hazar/hajar/thousand/थाउज़ेंड/थाउज़ंड/थाउसेंड/थाउसंड 100000=लाख/lakh/lakhs/lac/lacs/लैख 10000000=करोड़/crore/crores/karod/क्रोर 1000000=million/मिलियन
        """)
    private static let hundreds: Set = ["सौ", "sau", "hundred", "हंड्रेड"]
    private static let second: Set = ["second", "सेकंड", "सेकेंड"], point: Set = ["point", "पॉइंट", "प्वाइंट", "दशमलव"]
    private static let shortScales: [String: Double] = ["k": 1e3, "l": 1e5, "m": 1e6, "cr": 1e7]
    /// A small word such as दो ("two", but also "give") is only clearly a number in front of one of these.
    static let units = Set("""
        रुपये रुपए रुपया rupees rupaye rupay rs inr users user यूजर्स यूजर लोग log people percent प्रतिशत परसेंट दिन din days day हफ्ते हफ्तों hafte weeks week महीने mahine months month
        साल saal years year घंटे ghante hours hour बजे baje am pm तारीख tarikh designs screens pages
        यूजर परसेंट मंथ मंथ्स वीक वीक्स डेज ईयर ईयर्स इयर्स आवर्स रुपीस रुपीज पीपल एएम पीएम
        """.split(whereSeparator: \.isWhitespace).map { fold(String($0)) })

    static func numbers(_ t: [String]) -> [Number] {
        var out: [Number] = [], i = 0
        while i < t.count {
            var total = 0.0, cur: Double?, tens = false, clear = false, half = 0.0, j = i, unheard = false
            scan: while j < t.count {
                let w = t[j]
                if let v = Double(w), w.first!.isNumber {
                    guard cur == nil else { break scan }
                    cur = v; clear = true
                } else if w == "साढे" || w == "sadhe", cur == nil { half = 0.5
                } else if w == "डू", cur == nil, j + 1 < t.count, scales[t[j + 1]] != nil { cur = 2     // "दो लाख" heard as "do lakh"
                } else if let v = hindi[w] ?? english[w] {
                    if cur == nil { cur = v + half; half = 0; tens = english[w] != nil && v >= 20 }
                    else if tens, v < 10, english[w] != nil || second.contains(w) { cur! += v; tens = false }
                    else if cur! >= 100, cur!.truncatingRemainder(dividingBy: 100) == 0, v < 100 { cur! += v; tens = english[w] != nil && v >= 20 }
                    else { break scan }
                } else if second.contains(w), tens { cur! += 2; tens = false
                } else if point.contains(w), let whole = cur, j + 1 < t.count, let d = hindi[t[j + 1]] ?? english[t[j + 1]] ?? Double(t[j + 1]), d < 10 {
                    cur = whole + d / 10; clear = true; j += 1
                } else if hundreds.contains(w) { cur = (cur ?? 1) * 100; clear = true; tens = false
                } else if let s = scales[w] ?? (j > i && t[j - 1].first!.isNumber ? shortScales[w] : nil) {
                    // "… लाख पचास हज़ार" lost its first word. It could be any number of lakhs, so it stays as written.
                    if j == i, j + 1 < t.count, (hindi[t[j + 1]] ?? english[t[j + 1]] ?? Double(t[j + 1])) != nil { unheard = true }
                    total += (cur ?? 1) * s; cur = nil; clear = true; tens = false
                } else { break scan }
                j += 1
            }
            guard j > i, total > 0 || cur != nil else { i += 1; continue }
            if unheard { i = j; continue }
            let value = total + (cur ?? 0), next = j < t.count ? t[j] : ""
            // "do March" is 2 March in Hindi, but in "let's do March 22nd" the month already has its day.
            let after = j + 1 < t.count ? t[j + 1] : "", ownDay = value <= 10 && !clear && (Double(after) ?? hindi[after] ?? english[after]) != nil
            let nearMonth = (month(next) != nil && !ownDay) || (i > 0 && month(t[i - 1]) != nil) || (next == "of" && j + 1 < t.count && month(t[j + 1]) != nil)
            out.append(Number(value: value, range: i..<j, clear: clear || (value > 10 && value != 60) || nearMonth || units.contains(next)))
            i = j
        }
        return out
    }

    // MARK: Days and months

    private static func words(_ s: String) -> [String: Int] { table(s).mapValues(Int.init) }
    private static let months = words("""
        1=january/jan/जनवरी/जैनुअरी/जनुअरी 2=february/feb/फरवरी/फेब्रुअरी/फेबररी 3=march/mar/मार्च 4=april/apr/अप्रैल 5=may/मई/मे 6=june/jun/जून 7=july/jul/जुलाई 8=august/aug/अगस्त
        9=september/sept/sep/सितंबर/सितम्बर/सेप्टेंबर/सेप्टेम्बर 10=october/oct/अक्टूबर/अक्तूबर/ऑक्टोबर/ऑक्टूबर 11=november/nov/नवंबर/नवम्बर/नोवेंबर/नोवेम्बर 12=december/dec/दिसंबर/दिसम्बर/डिसेंबर/डिसेम्बर
        """)
    private static let weekdays = words("""
        1=sunday/रविवार/इतवार/संडे 2=monday/mon/सोमवार/मंडे 3=tuesday/tue/tues/मंगलवार/ट्यूसडे/ट्यूजडे 4=wednesday/wed/बुधवार/वेडनेसडे/वेडनसडे/वेन्सडे/वेनसडे/वेन्जडे
        5=thursday/thu/thurs/गुरुवार/गुरूवार/बृहस्पतिवार/वीरवार/थर्सडे/थर्स्डे 6=friday/fri/शुक्रवार/फ्राइडे/फ्रायडे 7=saturday/शनिवार/सैटरडे/सेटरडे
        """)
    private static let romanHindiDays = ["ravivar": 1, "itvar": 1, "somvar": 2, "mangalvar": 3, "budvar": 4, "guruvar": 5, "sukravar": 6, "sanivar": 7]
    static let offsets = words("0=today/tonight/aaj/आज/टुडे 1=tomorrow/kal/कल/टुमारो/टुमॉरो/टुमोरो 2=parso/parson/परसों/परसो")

    static func month(_ t: String) -> Int? { months[t] }
    static func weekday(_ t: String) -> Int? { weekdays[t] ?? (t.first?.isASCII == true ? romanHindiDays[phonetic(t)] : nil) }

    /// `liberal` reads every possible number ("दो" as 2) and suits the transcript. Strict reads only clear ones and suits a claim.
    public static func facts(_ s: String, names: [String] = [], liberal: Bool) -> Set<Fact> {
        let t = tokens(s), nums = numbers(t)
        var out = Set(nums.filter { liberal || $0.clear }.map { Fact.number($0.value) })
        if liberal {   // "वन थर्टी फाइव" is 135 as well as 1 and 35; "twenty twenty seven" is 2027
            for (a, b) in zip(nums, nums.dropFirst()) where a.range.upperBound == b.range.lowerBound && (1..<100).contains(a.value) && (10..<100).contains(b.value) {
                out.insert(.number(a.value * 100 + b.value))
            }
        }
        for (i, w) in t.enumerated() {
            if let m = month(w) {
                let besideNumber = nums.contains { $0.range.upperBound == i || $0.range.lowerBound == i + 1 || ($0.range.upperBound == i - 1 && t[i - 1] == "of") }
                if !["may", "mar", "मे"].contains(w) || besideNumber { out.insert(.month(m)) }
            }
            if let d = weekday(w) { out.insert(.weekday(d)) }
            if let o = offsets[w] { out.insert(.dayOffset(o == 1 && i > 1 && ["after", "आफ्टर"].contains(t[i - 1]) ? 2 : o)) }
            if let n = NameMatcher.match(w, in: names) { out.insert(.person(n)) }
        }
        return out
    }

    // MARK: Comparing

    /// How a word sounds, the same for both scripts: विक्रम and Vikram → "vikram".
    public static func phonetic(_ word: String) -> String {
        enum Sound { case consonant, vowel, silentVowel }      // silentVowel: the unwritten "a" after a bare consonant
        var p: [(String, Sound)] = [], open = false
        for u in fold(word).unicodeScalars {
            if let c = consonants[u] { if open { p.append(("a", .silentVowel)) }; p.append((c, .consonant)); open = true; continue }
            if let v = vowelSigns[u] { p.append((v, .vowel)); open = false; continue }
            if u == "्" { open = false; continue }
            if open, u.value >= 0x900, u.value < 0x980 { p.append(("a", .silentVowel)) }
            open = false
            if u == "ं" { p.append(("n", .consonant)) } else if let v = vowels[u] { p.append((v, .vowel)) }
            else if u.properties.isAlphabetic || u.properties.numericType != nil { p.append((String(u), .vowel)) }
        }
        // करना is said "karna", not "karana": the unwritten "a" is dropped between vowel+consonant and consonant+vowel.
        for i in p.indices.reversed() where p[i].1 == .silentVowel && i >= 2 && i + 2 < p.count {
            if p[i - 1].1 == .consonant, p[i - 2].1 != .consonant, p[i + 1].1 == .consonant, p[i + 2].1 != .consonant { p.remove(at: i) }
        }
        var s = p.map(\.0).joined()
        if s.first?.isASCII == true, word.unicodeScalars.allSatisfy(\.isASCII) {
            for (a, b) in [("chh", "c"), ("sh", "s"), ("ch", "c"), ("th", "t"), ("dh", "d"), ("ph", "f"), ("bh", "b"), ("kh", "k"), ("gh", "g"), ("jh", "j"),
                           ("aa", "a"), ("ee", "i"), ("oo", "u"), ("w", "v"), ("z", "j"), ("q", "k"), ("x", "ks")] { s = s.replacingOccurrences(of: a, with: b) }
        }
        return s.reduce(into: "") { if $0.last != $1 { $0.append($1) } }
    }
    private static let consonants: [Unicode.Scalar: String] = [
        "क": "k", "ख": "k", "ग": "g", "घ": "g", "ङ": "n", "च": "c", "छ": "c", "ज": "j", "झ": "j", "ञ": "n", "ट": "t", "ठ": "t", "ड": "d", "ढ": "d", "ण": "n",
        "त": "t", "थ": "t", "द": "d", "ध": "d", "न": "n", "प": "p", "फ": "f", "ब": "b", "भ": "b", "म": "m", "य": "y", "र": "r", "ल": "l", "व": "v", "श": "s", "ष": "s", "स": "s", "ह": "h"]
    private static let vowels: [Unicode.Scalar: String] = ["अ": "a", "आ": "a", "इ": "i", "ई": "i", "उ": "u", "ऊ": "u", "ए": "e", "ऐ": "ai", "ओ": "o", "औ": "au", "ऑ": "o", "ऋ": "ri"]
    private static let vowelSigns: [Unicode.Scalar: String] = ["ा": "a", "ि": "i", "ी": "i", "ु": "u", "ू": "u", "े": "e", "ै": "ai", "ो": "o", "ौ": "au", "ॉ": "o", "ॅ": "e", "ृ": "ri"]

    /// How well `needle` matches the best-fitting part of `haystack`: 1 = word for word.
    static func contains(_ needle: String, in haystack: String) -> Double {
        let n = Array(needle.unicodeScalars), h = Array(haystack.unicodeScalars)
        guard !n.isEmpty, !h.isEmpty else { return 0 }
        var row = Array(0...n.count), best = n.count
        for c in h {
            var diagonal = row[0]
            for i in 1...n.count { let up = row[i]; row[i] = min(up + 1, row[i - 1] + 1, diagonal + (n[i - 1] == c ? 0 : 1)); diagonal = up }
            best = min(best, row[n.count])
        }
        return 1 - Double(best) / Double(n.count)
    }

    /// A piece of speech, ready to compare in any spelling or script.
    struct Speech: Sendable {
        let words, sounds: String
        init(_ text: String) {
            let t = Normalizer.tokens(text)
            words = t.joined(separator: " "); sounds = t.map(Normalizer.phonetic).joined(separator: " ")
        }
        private init(words: String, sounds: String) { self.words = words; self.sounds = sounds }
        static func + (a: Speech, b: Speech) -> Speech { Speech(words: a.words + " " + b.words, sounds: a.sounds + " " + b.sounds) }

        func contains(_ quote: Speech) -> Double {
            let asWritten = Normalizer.contains(quote.words, in: words)
            return asWritten >= 0.85 ? asWritten : max(asWritten, Normalizer.contains(quote.sounds, in: sounds))
        }
    }

    static func similarity(_ a: String, _ b: String) -> Double {
        let x = Array(a), y = Array(b)
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        var row = Array(0...y.count)
        for i in 1...x.count {
            var diagonal = row[0]; row[0] = i
            for j in 1...y.count { let up = row[j]; row[j] = min(up + 1, row[j - 1] + 1, diagonal + (x[i - 1] == y[j - 1] ? 0 : 1)); diagonal = up }
        }
        return 1 - Double(row[y.count]) / Double(max(x.count, y.count))
    }
}
