import Observation
import SwiftUI
import TodoIslandCore

/// A task as the island draws it: a backend snapshot plus the color of its list.
struct TodoItem: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var notes: String?
    var due: Date?
    var dueHasTime: Bool
    var listID: String
    var listTitle: String
    var listColor: Color
    var priority: Int
    var created: Date?
    /// Tags the backend knows (Reminders' real tags); empty for backends without them.
    var labels: [String] = []

    /// Real tags plus `#tags` written in the notes, which is how the island moves items between sections.
    var tags: [String] { labels + NoteTags.tags(in: notes) }

    var isOverdue: Bool {
        guard let due else { return false }
        return dueHasTime ? due < .now : due < Calendar.current.startOfDay(for: .now)
    }

    var isDueToday: Bool {
        due.map { Calendar.current.isDateInToday($0) } ?? false
    }

    init(_ snapshot: TaskSnapshot, color: Color) {
        id = snapshot.id
        title = snapshot.title
        notes = snapshot.notes
        due = snapshot.due
        dueHasTime = snapshot.dueHasTime
        listID = snapshot.listID
        listTitle = snapshot.listTitle
        listColor = color
        priority = snapshot.priority
        created = snapshot.created
        labels = snapshot.labels
    }

    /// Dated items first (earliest first), then by priority (1 = high, 0 = none), then oldest first.
    static func ordered(_ lhs: TodoItem, _ rhs: TodoItem) -> Bool {
        switch (lhs.due, rhs.due) {
        case let (l?, r?) where l != r: return l < r
        case (.some, nil): return true
        case (nil, .some): return false
        default: break
        }
        let lp = lhs.priority == 0 ? 10 : lhs.priority
        let rp = rhs.priority == 0 ? 10 : rhs.priority
        if lp != rp { return lp < rp }
        return (lhs.created ?? .distantPast) < (rhs.created ?? .distantPast)
    }

    /// Priority-first order for when the island drives the backend's order: unset (0) goes last,
    /// ties fall back to the due-date/creation order.
    static func orderedByPriority(_ lhs: TodoItem, _ rhs: TodoItem) -> Bool {
        let lp = lhs.priority == 0 ? 10 : lhs.priority
        let rp = rhs.priority == 0 ? 10 : rhs.priority
        if lp != rp { return lp < rp }
        return ordered(lhs, rhs)
    }
}

struct TodoSection: Equatable {
    /// Section tag; nil for the single flat list.
    let title: String?
    let range: Range<Int>
}

struct TodoList: Identifiable, Equatable {
    let id: String
    let title: String
    let color: Color
}

/// Smart lists shared by every backend: Today = due today or overdue, Scheduled = has a due date.
enum TaskScope: String, CaseIterable {
    case all
    case today
    case scheduled

    var title: String {
        switch self {
        case .all: "全部"
        case .today: "今天"
        case .scheduled: "已计划"
        }
    }

    func includes(_ task: TaskSnapshot, now: Date = .now) -> Bool {
        switch self {
        case .all: return true
        case .scheduled: return task.due != nil
        case .today:
            guard let due = task.due else { return false }
            let calendar = Calendar.current
            let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
            return due < startOfTomorrow
        }
    }
}

extension Color {
    init(_ color: ListColor) {
        self.init(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
    }
}
