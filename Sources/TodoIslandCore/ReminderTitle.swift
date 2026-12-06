/// Inline title edits: EventKit gets the trimmed text, and a blank or unchanged edit is a no-op.
public enum ReminderTitle {
    /// The title to save for an inline edit, or nil when the edit should be ignored.
    public static func edited(_ text: String, original: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != original else { return nil }
        return trimmed
    }
}
