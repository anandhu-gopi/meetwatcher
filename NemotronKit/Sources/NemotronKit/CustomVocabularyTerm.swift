import Foundation

/// A single custom vocabulary entry.
public struct CustomVocabularyTerm: Codable, Sendable {
    public let text: String
    public let weight: Float?
    public let aliases: [String]?
    /// Optional pre-tokenized Parakeet TDT vocabulary IDs for this phrase.
    /// When present, decode-time biasing can operate directly on RNNT/TDT token IDs.
    public let tokenIds: [Int]?
    /// Optional pre-tokenized CTC vocabulary IDs for this phrase.
    /// This is used by the auxiliary CTC keyword spotter path and is distinct from
    /// the Parakeet TDT token IDs above.
    public let ctcTokenIds: [Int]?

    /// Optional per-term minimum string similarity for CTC rescoring.
    ///
    /// Overrides the vocabulary-level `CustomVocabularyContext.minSimilarity`
    /// for this term only. Lower values widen recall (more aggressive
    /// correction); higher values demand a closer match (fewer false
    /// replacements). When `nil`, the vocabulary-level / size-aware default is
    /// used. Vocabulary-wide safety guards (short-word, stopword-span, and
    /// length-ratio floors) still apply on top of this value, so a per-term
    /// override can only loosen matching down to those guards.
    public let minSimilarity: Float?

    /// Pre-computed lowercased text for efficient comparison (not serialized).
    public let textLowercased: String

    // Only encode/decode the original properties, not the cached ones
    private enum CodingKeys: String, CodingKey {
        case text, weight, aliases, tokenIds, ctcTokenIds, minSimilarity
    }

    /// Create a custom vocabulary term.
    /// - Parameters:
    ///   - text: The word or phrase to boost
    ///   - weight: Optional weight for the term
    ///   - aliases: Optional alternative spellings
    ///   - tokenIds: Optional pre-tokenized Parakeet TDT token IDs
    ///   - ctcTokenIds: Optional pre-tokenized CTC token IDs
    ///   - minSimilarity: Optional per-term minimum string similarity override
    ///     (falls back to the vocabulary-level threshold when `nil`)
    public init(
        text: String,
        weight: Float? = nil,
        aliases: [String]? = nil,
        tokenIds: [Int]? = nil,
        ctcTokenIds: [Int]? = nil,
        minSimilarity: Float? = nil
    ) {
        self.text = text
        self.weight = weight
        self.aliases = aliases
        self.tokenIds = tokenIds
        self.ctcTokenIds = ctcTokenIds
        self.minSimilarity = minSimilarity.map { Self.clampSimilarity($0) }
        self.textLowercased = text.lowercased()
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decode(String.self, forKey: .text)
        weight = try container.decodeIfPresent(Float.self, forKey: .weight)
        aliases = try container.decodeIfPresent([String].self, forKey: .aliases)
        tokenIds = try container.decodeIfPresent([Int].self, forKey: .tokenIds)
        ctcTokenIds = try container.decodeIfPresent([Int].self, forKey: .ctcTokenIds)
        minSimilarity = try container.decodeIfPresent(Float.self, forKey: .minSimilarity)
            .map { Self.clampSimilarity($0) }
        textLowercased = text.lowercased()
    }

    /// Clamp a similarity threshold into the valid [0, 1] range so malformed
    /// config values cannot disable or invert the rescoring gate.
    private static func clampSimilarity(_ value: Float) -> Float {
        min(1.0, max(0.0, value))
    }
}
