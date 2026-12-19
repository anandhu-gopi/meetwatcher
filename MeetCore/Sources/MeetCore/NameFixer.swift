import Foundation

/// Finds the typed names in speech, whatever the script or small mishearing (बिक्रम → Vikram).
enum NameMatcher {
    /// Everyday words that sound like a name ("कारण" = reason, not Karan).
    private static let everyday = Set("कारण हरी आशा मेरा मेरी मन नया मान समय कमाल सकती सकते करती दिया राय part may will mark grace hope".split(separator: " ").map { Normalizer.fold(String($0)) })

    static func match(_ word: String, in names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        let w = Normalizer.phonetic(word), common = everyday.contains(Normalizer.fold(word))
        let scored = names.map { name in
            (name, name.split(separator: " ").map { part in
                let p = Normalizer.phonetic(String(part))
                if Normalizer.fold(String(part)) == Normalizer.fold(word) { return 2.0 }
                if common || p.count < 2 { return 0 }
                // One wrong sound in a short name is often another name or word: करें/Karan, मोहन/Rohan, सही/Sahil.
                return p.count < 6 ? (p == w ? 1 : 0) : Normalizer.similarity(p, w)
            }.max() ?? 0)
        }
        return scored.filter { $0.1 >= 0.8 }.max { $0.1 < $1.1 }?.0      // best, not first: Sneha and Neha can be in one meeting
    }
}

public enum NameFixer {
    private static let monthNames = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    private static let dayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    static func label(_ f: Fact) -> String {
        switch f {
        case .number(let n): grouped(n)
        case .month(let m): monthNames[m - 1]
        case .weekday(let d): dayNames[d - 1]
        case .dayOffset(let o): ["today", "tomorrow", "the day after tomorrow"][min(o, 2)]
        case .person(let p): p
        }
    }
    /// 250000 → 2,50,000
    static func grouped(_ n: Double) -> String { n.formatted(.number.grouping(n < 10_000 ? .never : .automatic).locale(Locale(identifier: "en_IN"))) }

    /// What the screen shows: typed spelling for names, digits where a number is certain, capitals for days and months.
    public static func display(_ text: String, names: [String]) -> String {
        let words = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        // Only plain words can be rewritten safely; anything with punctuation or symbols stays as it came.
        let t = words.map { w in let k = Normalizer.tokens(w); return k.count == 1 && k[0] == Normalizer.fold(w) ? k[0] : "\u{0}" }
        let all = Normalizer.numbers(t)
        let nums = all.filter { n in
            // "one thirty five" is 135, "five thirty" is half past five: two numbers side by side stay as spoken.
            let alone = !all.contains { $0.range.upperBound == n.range.lowerBound || $0.range.lowerBound == n.range.upperBound }
            let last = t[n.range.upperBound - 1], ordinal = ["th", "rd", "st", "थ", "र्ड", "र्स्ट", "वीं"].contains { last.hasSuffix(Normalizer.fold($0)) }
            let besideMonth = [n.range.lowerBound - 1, n.range.upperBound].contains { t.indices.contains($0) && Normalizer.month(t[$0]) != nil }
            return n.clear && alone && (!ordinal || besideMonth) && n.value != 1 && !t[n.range].contains("\u{0}")
        }
        var out: [String] = [], i = 0
        while i < words.count {
            if let n = nums.first(where: { $0.range.lowerBound == i }) {
                out.append(t[n.range].count == 1 && t[i].first!.isNumber ? words[i] : grouped(n.value)); i = n.range.upperBound; continue
            }
            if let name = NameMatcher.match(t[i], in: names) { out.append(name.split(separator: " ").first.map(String.init) ?? name) }
            else if words[i].first?.isASCII == true, !["may", "mar"].contains(t[i]), let m = Normalizer.month(t[i]) { out.append(monthNames[m - 1]) }
            else if ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"].contains(t[i]) { out.append(t[i].capitalized) }
            else { out.append(words[i]) }
            i += 1
        }
        return out.joined(separator: " ")
    }
}
