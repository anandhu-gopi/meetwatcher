import Foundation
import MeetCore

/// Cuts words into lines and decides who said each one.
enum Lines {
    static let pause = 0.9, longest = 18.0

    static func text(_ words: ArraySlice<Word>) -> String { words.map(\.text).joined(separator: " ") }

    /// Where a new line starts. A line ends at a pause, at a change of voice, or at a sentence end once it is long.
    static func cut(_ words: [Word], voice: [Int?] = []) -> [Range<Int>] {
        var out: [Range<Int>] = [], from = 0
        for i in words.indices.dropFirst() {
            let long = words[i - 1].end - words[from].start
            let sentence = words[i - 1].text.last.map { ".?!।".contains($0) } ?? false
            let turn = !voice.isEmpty && voice[i] != voice[i - 1]
            if turn || words[i].start - words[i - 1].end >= pause || (sentence && long >= 5) || long >= longest {
                out.append(from..<i)
                from = i
            }
        }
        if from < words.count { out.append(from..<words.count) }
        return out
    }

    /// Every real Hindi sentence has some of these. Left out: the ones that are also how English sounds, like इस (is), की (key), ही (he).
    private static let hindi = Set("""
        है हैं हूँ हूं हो होगा होगी होता होती हुआ था थी थे भी तो ना न नहीं मत का के को में पर ने और कि जो यह ये वह वो उस उसे उन मैं मुझे मेरा मेरे मेरी \
        हम हमें हमारा हमारे आप आपको आपका तुम तुम्हारा कर करो करना करने करते करता करती करेंगे करूंगा करूंगी किया लिए लिया रहा रहे रही गया गए गई दिया देना दूंगा दूंगी लूंगा लूंगी \
        क्या कौन कब कहाँ कहां कैसे क्यों कितना कितने कुछ कोई किसी सब सभी बहुत अब अभी फिर तक साथ बाद पहले एक ठीक हाँ हां जी अच्छा सही बिल्कुल लेकिन मतलब अगर जब तब \
        दिन बात लोग वाला वाले वाली अपना अपने यार चलो बस यहाँ यहां वहाँ वहां जैसे ऐसे थोड़ा ज्यादा कल आज
        """.split(separator: " ").map(String.init))

    /// How many words the first complete phrase has: up to a short gap, or to the widest gap when someone talks without one.
    /// Nil while it is still going on.
    static func phrase(_ words: [Word], heard: Double) -> Int? {
        func gap(_ i: Int) -> Double { words[i].start - words[i - 1].end }
        guard let first = words.first, let last = words.last else { return nil }
        if let i = words.indices.dropFirst().first(where: { gap($0) >= 0.6 }) { return i }
        if heard - last.end >= 1.2 { return words.count }
        return last.end - first.start > 12 ? words.indices.dropFirst().dropLast().max { gap($0) < gap($1) } : nil
    }

    static func isEnglishInHindiLetters(_ words: [String]) -> Bool {
        let w = words.map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { $0.unicodeScalars.contains { (0x900...0x963).contains($0.value) } }
        return w.count >= 2 && w.count * 2 > words.count && Double(w.count(where: hindi.contains)) < 0.1 * Double(w.count)
    }

    /// Voices that really took part, most talkative first. `people` limits it when the user says how many there were.
    static func present(_ v: Voices, people: Int?) -> [Int] {
        let steps = v.likely.count / Voices.count
        var talk = [Double](repeating: 0, count: Voices.count)
        for s in 0..<steps { for p in 0..<Voices.count { talk[p] += Double(v.likely[s * Voices.count + p]) } }
        talk = talk.map { $0 / 255 * Voices.step }
        let order = talk.indices.sorted { talk[$0] > talk[$1] }
        if let people { return Array(order.prefix(people).filter { talk[$0] > 0.2 }) }
        return order.filter { talk[$0] >= max(1.5, talk.max()! * 0.02) }
    }

    /// The most likely voice for each word. Nil when nobody was heard there.
    static func voices(_ words: [Word], _ v: Voices, people: Int?) -> [Int?] {
        let who = present(v, people: people), steps = v.likely.count / Voices.count
        guard !who.isEmpty else { return words.map { _ in nil } }
        var out: [Int?] = words.map { w in
            let a = max(0, min(steps - 1, Int((w.start - 0.15) / Voices.step))), b = max(a, min(steps - 1, Int((w.end + 0.15) / Voices.step)))
            let score = who.map { p in (a...b).reduce(0) { $0 + Int(v.likely[$1 * Voices.count + p]) } }
            let best = score.indices.max { score[$0] < score[$1] }!
            return score[best] > 20 * (b - a + 1) ? who[best] : nil
        }
        for i in out.indices where out[i] == nil { out[i] = i > 0 ? out[i - 1] : out.first { $0 != nil } ?? nil }
        // One stray word inside someone's sentence is a mistake far more often than an interruption.
        for i in out.indices.dropFirst().dropLast() where out[i - 1] == out[i + 1] && out[i] != out[i - 1]
            && words[i + 1].start - words[i - 1].end < pause { out[i] = out[i - 1] }
        return out
    }

    /// The person wearing the phone is clearly louder than everyone else. On a table, nobody is.
    static func wearer(_ v: Voices, among who: [Int]) -> Int? {
        var sum = [Double](repeating: 0, count: Voices.count), n = sum
        for s in 0..<min(v.loud.count, v.likely.count / Voices.count) {
            let row = who.filter { v.likely[s * Voices.count + $0] > 128 }
            guard row.count == 1 else { continue }
            sum[row[0]] += Double(v.loud[s]); n[row[0]] += 1
        }
        let loud = who.filter { n[$0] > 12 }.map { ($0, sum[$0] / n[$0]) }.sorted { $0.1 > $1.1 }
        return loud.count > 1 && loud[0].1 - loud[1].1 >= 6 ? loud[0].0 : nil
    }
}

/// Who is speaking while the recording runs, numbered in the order they were first heard, as after Stop.
struct LiveVoices {
    static let enough = 0.8      // seconds of clear speech before a voice counts as a new person
    private var order: [Int] = [], speaking: Int?

    /// Everyone who started to speak since the last call, and how many seconds before the end of `v` they were last heard.
    mutating func new(in v: Voices) -> [(voice: SpeakerID, late: TimeInterval)] {
        let rows = [UInt8](v.likely), steps = rows.count / Voices.count
        var clear = [Int](repeating: 0, count: Voices.count), end = clear, last = clear, first = clear
        for s in 0..<steps { for p in 0..<Voices.count where rows[s * Voices.count + p] > 128 {
            if clear[p] == 0 { first[p] = s }
            clear[p] += 1
            last[p] = s
            if s >= steps - 4 { end[p] += 1 }
        } }
        let joined = clear.indices.filter { !order.contains($0) && Double(clear[$0]) * Voices.step >= Self.enough }.sorted { first[$0] < first[$1] }
        order += joined
        let now = order.filter { end[$0] >= 2 }.max { end[$0] < end[$1] }
        var out = joined.filter { $0 != now }
        if let now, now != speaking { out.append(now); speaking = now }
        return out.map { (order.firstIndex(of: $0)!, Double(steps - 1 - last[$0]) * Voices.step) }
    }
}
