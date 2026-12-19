/// "Hi, I'm Priya" / "मैं राहुल" links a voice to a name. Only names typed before the meeting count, so nothing is guessed.
public enum Introductions {
    private static let before: [[String]] = [["i'm"], ["im"], ["i", "am"], ["this", "is"], ["name", "is"], ["main"], ["mai"], ["मैं"], ["मेन"], ["में"], ["मै"],
                                             ["नाम"], ["naam"], ["आई", "एम"], ["आइ", "एम"], ["आय", "एम"], ["आयम"], ["आईएम"], ["दिस", "इज़"], ["दिस", "इज"], ["नेम", "इज़"], ["नेम", "इज"]]
    /// "मैं Rahul से बात करूंगा" is about Rahul, not from him.
    private static let about: Set<String> = ["से", "को", "का", "की", "के", "ने", "पर", "se", "ko", "ka", "ki", "ke", "ne", "par", "and", "will", "ji's"]

    public static func find(in lines: [TranscriptLine], names: [String]) -> [SpeakerID: String] {
        var out: [SpeakerID: String] = [:]
        for line in lines {
            guard let who = line.speaker, out[who] == nil else { continue }
            let words = line.text.lowercased().replacingOccurrences(of: "’", with: "'").split { " ,.!?।-".contains($0) }.map(String.init)
            for i in words.indices.dropFirst() {
                guard let name = NameMatcher.match(words[i], in: names), !out.values.contains(name),
                      !(i + 1 < words.count && about.contains(words[i + 1])),
                      before.contains(where: { $0.count <= i && Array(words[(i - $0.count)..<i]) == $0 }) else { continue }
                out[who] = name
                break
            }
        }
        return out
    }
}
