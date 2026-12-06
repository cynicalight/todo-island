import Foundation
import SQLite3

/// Reminders tags. EventKit doesn't expose them, so they're read (read-only) from the Reminders
/// app's own Core Data stores. The schema is private and may change with macOS updates; any
/// failure returns nil and the island falls back to "untagged" for every reminder.
enum ReminderTags {
    private static let storesURL = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Group Containers/group.com.apple.reminders/Container_v1/Stores")

    // ZDACALENDARITEMUNIQUEIDENTIFIER is what EventKit returns as `calendarItemIdentifier`.
    private static let query = """
        SELECT r.ZDACALENDARITEMUNIQUEIDENTIFIER, l.ZNAME
        FROM ZREMCDOBJECT o
        JOIN ZREMCDREMINDER r ON r.Z_PK = o.ZREMINDER3
        JOIN ZREMCDHASHTAGLABEL l ON l.Z_PK = o.ZHASHTAGLABEL
        WHERE o.ZMARKEDFORDELETION = 0 AND r.ZMARKEDFORDELETION = 0 AND r.ZCOMPLETED = 0
          AND r.ZDACALENDARITEMUNIQUEIDENTIFIER IS NOT NULL AND l.ZNAME IS NOT NULL
        """

    /// Tag names per reminder `calendarItemIdentifier`, or nil when the stores can't be read.
    static func load() -> [String: [String]]? {
        guard let files = try? FileManager.default.contentsOfDirectory(at: storesURL, includingPropertiesForKeys: nil)
        else { return nil }
        let stores = files.filter { $0.lastPathComponent.hasPrefix("Data-") && $0.pathExtension == "sqlite" }
        guard !stores.isEmpty else { return nil }
        var tags: [String: [String]] = [:]
        for store in stores {
            guard read(store, into: &tags) else { return nil }
        }
        return tags
    }

    private static func read(_ url: URL, into tags: inout [String: [String]]) -> Bool {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "mode", value: "ro")]
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(components.string!, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK
        else { return false }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { return false }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                guard let id = sqlite3_column_text(statement, 0), let name = sqlite3_column_text(statement, 1)
                else { continue }
                tags[String(cString: id), default: []].append(String(cString: name))
            case SQLITE_DONE:
                return true
            default:
                return false
            }
        }
    }
}
