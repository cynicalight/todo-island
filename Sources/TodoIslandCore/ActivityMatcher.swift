import Foundation
import NaturalLanguage

/// Matches the current activity (window title + OCR text) against reminder titles.
public enum ActivityMatcher {
    public struct Candidate: Sendable, Equatable {
        public let id: String
        public let title: String
        fileprivate let normalized: String
        fileprivate let words: Set<String>

        public init(id: String, title: String) {
            self.id = id
            self.title = title
            normalized = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            words = tokens(in: normalized)
        }
    }

    /// Fraction of a title's meaningful tokens that must appear in the context.
    public static let defaultThreshold = 0.5

    public static func bestMatch(
        context: String,
        candidates: [Candidate],
        threshold: Double = defaultThreshold
    ) -> String? {
        guard !candidates.isEmpty else { return nil }
        let ctx = context.lowercased()
        guard !ctx.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let ctxTokens = tokens(in: ctx)
        var best: (id: String, score: Double, length: Int)?
        for candidate in candidates {
            let s = score(candidate, context: ctx, contextTokens: ctxTokens)
            guard s >= threshold else { continue }
            let length = candidate.title.count
            if let b = best, s < b.score || (s == b.score && length <= b.length) { continue }
            best = (candidate.id, s, length)
        }
        return best?.id
    }

    /// `context` must already be lowercased.
    private static func score(_ candidate: Candidate, context: String, contextTokens: Set<String>) -> Double {
        let t = candidate.normalized
        guard t.count >= 2 else { return 0 }
        if containsWhole(t, in: context) { return 1 }
        guard !candidate.words.isEmpty else { return 0 }
        var hits = 0
        for token in candidate.words {
            // CJK text tokenizes differently inside long OCR strings, so fall back to substring search.
            if contextTokens.contains(token) || (containsCJK(token) && context.contains(token)) { hits += 1 }
        }
        return Double(hits) / Double(candidate.words.count)
    }

    /// CJK has no word boundaries, so substring search; Latin requires word boundaries ("gym" ≠ "gymnastics").
    static func containsWhole(_ phrase: String, in context: String) -> Bool {
        guard context.contains(phrase) else { return false }
        if containsCJK(phrase) { return true }
        let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: phrase) + "(?![\\p{L}\\p{N}])"
        return context.range(of: pattern, options: .regularExpression) != nil
    }

    public static func tokens(in text: String) -> Set<String> {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var out = Set<String>()
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let token = text[range].lowercased()
            if isMeaningful(token) { out.insert(token) }
            return true
        }
        return out
    }

    static func isMeaningful(_ token: String) -> Bool {
        if containsCJK(token) { return token.count >= 2 }
        guard token.count >= 3, !stopwords.contains(token) else { return false }
        return token.unicodeScalars.contains { CharacterSet.letters.contains($0) }
    }

    static func containsCJK(_ s: String) -> Bool {
        s.unicodeScalars.contains {
            (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value)
                || (0x3040...0x30FF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value)
        }
    }

    static let stopwords: Set<String> = [
        "the", "and", "for", "with", "from", "this", "that", "into", "about", "your", "you",
    ]
}
