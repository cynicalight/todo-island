/// `#tag` words in a reminder's notes. EventKit can't write real Reminders tags, so moving a
/// reminder between island sections writes the section's `#tag` into its notes instead.
public enum NoteTags {
    /// Tags written as `#word` in `notes` (the `#` must start a word), without the `#`.
    public static func tags(in notes: String?) -> [String] {
        guard let notes else { return [] }
        return tokens(in: notes).map { String(notes[$0].dropFirst()) }
    }

    /// `notes` without the `#tags` in `removed` (case-insensitive); lines left blank are dropped.
    /// nil when nothing but whitespace remains.
    public static func removing(_ removed: [String], from notes: String?) -> String? {
        guard let notes else { return nil }
        let drop = Set(removed.map { $0.lowercased() })
        let lines = notes.split(separator: "\n", omittingEmptySubsequences: false).compactMap { line -> String? in
            let hits = tokens(in: line).filter { drop.contains(line[$0].dropFirst().lowercased()) }
            guard !hits.isEmpty else { return String(line) }
            var text = String(line)
            for range in hits.reversed() {
                let lower = text.index(text.startIndex, offsetBy: line.distance(from: line.startIndex, to: range.lowerBound))
                let upper = text.index(lower, offsetBy: line.distance(from: range.lowerBound, to: range.upperBound))
                text.removeSubrange(lower..<upper)
            }
            let squeezed = text.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
            return squeezed.trimmingCharacters(in: .whitespaces).isEmpty ? nil : squeezed
        }
        let result = lines.joined(separator: "\n")
        return result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : result
    }

    /// Notes for a reminder moved into the section `tag` (nil = the untagged catch-all section):
    /// every section marker is removed, then `#tag` becomes the first line.
    public static func moving(_ notes: String?, to tag: String?, sections: [String]) -> String? {
        composing(marker: tag, body: removing(sections, from: notes))
    }

    /// The section the notes are marked for: the first `#tag` naming one of `sections`, in that section's spelling.
    public static func sectionMarker(in notes: String?, sections: [String]) -> String? {
        for tag in tags(in: notes) {
            if let section = sections.first(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) { return section }
        }
        return nil
    }

    /// `#marker` on the first line, then `body` trimmed; nil when both are empty.
    public static func composing(marker: String?, body: String?) -> String? {
        let text = body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let marker else { return text.isEmpty ? nil : text }
        return text.isEmpty ? "#" + marker : "#" + marker + "\n" + text
    }

    private static func isTagCharacter(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "_" || c == "-"
    }

    private static func tokens<S: StringProtocol>(in text: S) -> [Range<S.Index>] {
        var result: [Range<S.Index>] = []
        var index = text.startIndex
        var previous: Character?
        while index < text.endIndex {
            let c = text[index]
            if c == "#", previous.map({ $0.isWhitespace }) ?? true {
                var end = text.index(after: index)
                while end < text.endIndex, isTagCharacter(text[end]) { end = text.index(after: end) }
                if end > text.index(after: index) {
                    result.append(index..<end)
                    previous = text[text.index(before: end)]
                    index = end
                    continue
                }
            }
            previous = c
            index = text.index(after: index)
        }
        return result
    }
}
