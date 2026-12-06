/// Island sections keyed by Reminders tags. A reminder goes to the first section whose tag it has;
/// reminders matching none go to the last section, so "ongoing, todo" means "tagged ongoing, then the rest".
public enum TagSections {
    /// Section tags from the settings text ("ongoing, #todo"): `#` and blanks dropped, duplicates removed.
    public static func parse(_ text: String) -> [String] {
        var seen = Set<String>()
        return text
            .split(whereSeparator: { $0 == "," || $0 == "，" || $0.isNewline })
            .map(normalize)
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// Index into `sections` for a reminder with `tags`; nil only when there are no sections.
    public static func section(for tags: [String], in sections: [String]) -> Int? {
        guard !sections.isEmpty else { return nil }
        let own = Set(tags.map { normalize($0).lowercased() })
        return sections.firstIndex { own.contains($0.lowercased()) } ?? sections.count - 1
    }

    /// Items regrouped section by section; order inside a section is kept.
    public static func group<T>(_ items: [T], sections: [String], tags: (T) -> [String]) -> [[T]] {
        guard !sections.isEmpty else { return [items] }
        var groups = Array(repeating: [T](), count: sections.count)
        for item in items {
            groups[section(for: tags(item), in: sections)!].append(item)
        }
        return groups
    }

    private static func normalize<S: StringProtocol>(_ raw: S) -> String {
        var tag = raw.trimmingCharacters(in: .whitespaces)
        while tag.hasPrefix("#") { tag.removeFirst() }
        return tag.trimmingCharacters(in: .whitespaces)
    }
}
