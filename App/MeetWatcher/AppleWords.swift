import NaturalLanguage
import UIKit

/// Apple's own spell checker, which works offline. Only for plain English: in Hindi written with English letters it turns "dega" into "mega".
enum AppleWords {
    /// `right` is nil for a name it does not know. Its guesses for those are bad ("Dakachi" becomes "Dakota"), so only the user can say.
    struct Doubt: Equatable { let word: String, right: String? }

    private static let checker = UITextChecker()

    static func doubts(in line: String) -> [Doubt] {
        let count = line.split(separator: " ").count, text = line as NSString, all = NSRange(location: 0, length: text.length)
        guard count >= 4, NLLanguageRecognizer.dominantLanguage(for: line) == .english else { return [] }
        var out: [Doubt] = [], unknown = 0, at = 0
        while at < text.length {
            let range = checker.rangeOfMisspelledWord(in: line, range: all, startingAt: at, wrap: false, language: "en_IN")
            guard range.location != NSNotFound else { break }
            at = range.location + max(1, range.length)
            unknown += 1
            let word = text.substring(with: range)
            guard word.count >= 3, word != word.uppercased(), word.allSatisfy(\.isLetter) else { continue }
            if word.first!.isUppercase {
                out.append(Doubt(word: word, right: nil))
            } else if let best = checker.guesses(forWordRange: range, in: line, language: "en_IN")?.first,
                      best.lowercased() != word, best.first == word.first, best.allSatisfy(\.isLetter) {       // "figma" is not "sigma"
                out.append(Doubt(word: word, right: best))
            }
        }
        return unknown * 4 <= count ? out : []      // many unknown words: not English after all
    }
}
