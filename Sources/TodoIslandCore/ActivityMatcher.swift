import Foundation
import NaturalLanguage

/// Matches the current activity (window title + OCR text) against reminder titles.
public enum ActivityMatcher {
    public struct Candidate: Sendable, Equatable {
        public let id: String
        public let title: String
        public init(id: String, title: String) {
            self.id = id
            self.title = title
        }
    }

    /// Fraction of a title's meaningful tokens that must appear in the context.
    public static let defaultThreshold = 0.5

    public static func bestMatch(
        context: String,
        candidates: [Candidate],
        threshold: Double = defaultThreshold
    ) -> String? {
        let ctx = context.lowercased()
        guard !ctx.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let ctxTokens = tokens(in: ctx)
        var best: (id: String, score: Double, length: Int)?
        for candidate in candidates {
            let s = score(title: candidate.title, context: ctx, contextTokens: ctxTokens)
            guard s >= threshold else { continue }
            let length = candidate.title.count
            if let b = best, s < b.score || (s == b.score && length <= b.length) { continue }
            best = (candidate.id, s, length)
        }
        return best?.id
    }

    /// `context` must already be lowercased.
    static func score(title: String, context: String, contextTokens: Set<String>) -> Double {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard t.count >= 2 else { return 0 }
        if containsWhole(t, in: context) { return 1 }
        let titleTokens = tokens(in: t)
        guard !titleTokens.isEmpty else { return 0 }
        let hits = titleTokens.filter { token in
            // CJK text tokenizes differently inside long OCR strings, so fall back to substring search.
            contextTokens.contains(token) || (containsCJK(token) && context.contains(token))
        }.count
        return Double(hits) / Double(titleTokens.count)
    }

    /// CJK has no word boundaries, so substring search; Latin requires word boundaries ("gym" ≠ "gymnastics").
    static func containsWhole(_ phrase: String, in context: String) -> Bool {
        if containsCJK(phrase) { return context.contains(phrase) }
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
