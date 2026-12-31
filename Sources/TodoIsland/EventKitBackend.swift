import AppKit
import EventKit
import TodoIslandCore

/// Apple Reminders via EventKit. Tags come from the Reminders database (private format, read-only),
/// because EventKit doesn't expose them.
@MainActor
final class EventKitBackend: TaskBackend {
    let kind = BackendKind.reminders
    private(set) var lists: [TaskListSnapshot] = []
    var onChange: (() -> Void)?

    var notice: BackendNotice? {
        tagsUnavailable ? .remindersTagsNeedFullDiskAccess : nil
    }

    private let store = EKEventStore()
    private var observer: NSObjectProtocol?
    /// Lists hidden in Settings at the last fetch; `add` saves into a visible one.
    private var lastExcluded: Set<String> = []
    private var tagsUnavailable = false

    func start() async throws -> BackendAccess {
        guard try await store.requestFullAccessToReminders() else { return .denied }
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: store, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onChange?()
            }
        }
        return .granted
    }

    func fetch(excluding excluded: Set<String>, needsLabels: Bool) async throws -> TaskFetch {
        lastExcluded = excluded
        let calendars = store.calendars(for: .reminder)
        lists = calendars.map {
            TaskListSnapshot(id: $0.calendarIdentifier, title: $0.title, color: ListColor(cgColor: $0.cgColor))
        }
        let selected = calendars.filter { !excluded.contains($0.calendarIdentifier) }
        // An empty calendar array would mean "all lists" to EventKit.
        guard !selected.isEmpty else { return TaskFetch(lists: lists, tasks: []) }

        // Tags come from disk, off the main actor, while EventKit fetches.
        let tagsTask = needsLabels ? Task.detached(priority: .userInitiated) { ReminderTags.load() } : nil
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: selected)
        let reminders: [EKReminder] = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: reminders ?? [])
            }
        }
        let tags = await tagsTask?.value
        tagsUnavailable = needsLabels && tags == nil
        let tasks = reminders.compactMap { reminder in
            snapshot(reminder, labels: tags?[reminder.calendarItemIdentifier] ?? [])
        }
        return TaskFetch(lists: lists, tasks: tasks)
    }

    func complete(id: String) async throws {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        reminder.isCompleted = true
        try save(reminder)
    }

    func edit(id: String, title: String?, notes: String?) async throws {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        if let title { reminder.title = title }
        if let notes { reminder.notes = notes.isEmpty ? nil : notes }
        try save(reminder)
    }

    func setDue(id: String, due: Date?) async throws {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        guard let due else {
            reminder.dueDateComponents = nil
            try save(reminder)
            return
        }
        let calendar = Calendar.current
        var components = calendar.dateComponents([.year, .month, .day], from: due)
        // A reminder that already carried a time keeps it; only the day is being picked here.
        if let old = reminder.dueDateComponents, old.hour != nil {
            components.hour = old.hour
            components.minute = old.minute
            components.second = old.second
        }
        reminder.dueDateComponents = components
        try save(reminder)
    }

    var newTaskListID: String? { newTaskCalendar()?.calendarIdentifier }

    func add(title: String, due: Date?) async throws -> String {
        guard let calendar = newTaskCalendar() else { throw TaskBackendError.noTaskList }
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.calendar = calendar
        // Like adding inside Reminders' Today / Scheduled lists: date it today (all-day) so it stays in scope.
        if let due {
            reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day], from: due)
        }
        try save(reminder)
        return reminder.calendarItemIdentifier
    }

    /// A list the island shows, or the new reminder would vanish right away.
    private func newTaskCalendar() -> EKCalendar? {
        let visible = store.calendars(for: .reminder).filter { !lastExcluded.contains($0.calendarIdentifier) }
        let defaultCalendar = store.defaultCalendarForNewReminders()
        return visible.first(where: { $0.calendarIdentifier == defaultCalendar?.calendarIdentifier })
            ?? visible.first(where: \.allowsContentModifications)
    }

    private func save(_ reminder: EKReminder) throws {
        do {
            try store.save(reminder, commit: true)
        } catch {
            store.reset()
            throw error
        }
    }

    private func snapshot(_ reminder: EKReminder, labels: [String]) -> TaskSnapshot {
        let components = reminder.dueDateComponents
        return TaskSnapshot(
            id: reminder.calendarItemIdentifier,
            title: reminder.title ?? "",
            notes: reminder.notes,
            due: components.flatMap { Calendar.current.date(from: $0) },
            dueHasTime: components?.hour != nil,
            listID: reminder.calendar?.calendarIdentifier ?? "",
            listTitle: reminder.calendar?.title ?? "",
            priority: reminder.priority,
            created: reminder.creationDate,
            labels: labels
        )
    }
}

extension ListColor {
    init(cgColor: CGColor) {
        let converted = NSColor(cgColor: cgColor)?.usingColorSpace(.sRGB)
        self.init(
            red: Double(converted?.redComponent ?? 0.5),
            green: Double(converted?.greenComponent ?? 0.5),
            blue: Double(converted?.blueComponent ?? 0.5),
            alpha: Double(converted?.alphaComponent ?? 1)
        )
    }
}
