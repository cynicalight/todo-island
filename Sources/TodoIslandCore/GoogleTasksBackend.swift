import Foundation

/// Google Tasks as a `TaskBackend`. Lists and tasks are fetched on every reload (the API has no
/// change feed), so the store polls this; ordering stays local because the API has no order field
/// the island could write.
@MainActor
public final class GoogleTasksBackend: TaskBackend {
    public let kind = BackendKind.googleTasks
    public private(set) var lists: [TaskListSnapshot] = []
    public var notice: BackendNotice? { nil }
    public var supportsPriorityOrder: Bool { false }
    public var onChange: (() -> Void)?

    private let client: GoogleTasksClient
    private let tokens: any AccessTokenSource
    private let calendar: Calendar
    /// Lists visible at the last fetch; new tasks go to the first one.
    private var visibleListIDs: [String] = []

    public init(tokens: any AccessTokenSource, transport: any HTTPTransport, calendar: Calendar = .current) {
        self.tokens = tokens
        self.calendar = calendar
        self.client = GoogleTasksClient(transport: transport, tokens: tokens)
    }

    public func start() async throws -> BackendAccess {
        do {
            _ = try await tokens.accessToken()
            return .granted
        } catch {
            return .denied
        }
    }

    public func fetch(excluding excluded: Set<String>, needsLabels: Bool) async throws -> TaskFetch {
        let remote = try await client.taskLists()
        lists = remote.map { TaskListSnapshot(id: $0.id, title: $0.displayTitle, color: ListColor.hashed($0.id)) }
        let selected = remote.filter { !excluded.contains($0.id) }
        visibleListIDs = selected.map(\.id)
        var tasks: [TaskSnapshot] = []
        for list in selected {
            for task in try await client.tasks(listID: list.id) {
                if let snapshot = snapshot(task, list: list) { tasks.append(snapshot) }
            }
        }
        return TaskFetch(lists: lists, tasks: tasks)
    }

    public func complete(id: String) async throws {
        let ref = try GoogleTaskRef.split(id)
        _ = try await client.patch(listID: ref.listID, taskID: ref.taskID, GoogleTaskWrite(status: "completed"))
    }

    public func edit(id: String, title: String?, notes: String?) async throws {
        guard title != nil || notes != nil else { return }
        let ref = try GoogleTaskRef.split(id)
        // nil leaves the notes alone; "" clears them, which is what the store sends for an emptied body.
        _ = try await client.patch(listID: ref.listID, taskID: ref.taskID, GoogleTaskWrite(title: title, notes: notes))
    }

    public func add(title: String, due: Date?) async throws {
        guard let listID = visibleListIDs.first ?? lists.first?.id else { throw TaskBackendError.noTaskList }
        let dueString = due.map { GoogleDate.dueString(forLocalDay: $0, calendar: calendar) }
        _ = try await client.insert(listID: listID, GoogleTaskWrite(title: title, due: dueString))
    }

    /// Google Tasks has no priority field; the store keeps the order locally instead.
    public func applyOrder(_ assignments: [PriorityAssignment]) async throws {}

    // MARK: Mapping

    private func snapshot(_ task: GoogleTask, list: GoogleTaskList) -> TaskSnapshot? {
        guard task.deleted != true, task.hidden != true, task.status != "completed" else { return nil }
        let title = (task.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let notes = task.notes.flatMap { $0.isEmpty ? nil : $0 }
        return TaskSnapshot(
            id: GoogleTaskRef.id(listID: list.id, taskID: task.id),
            title: title,
            notes: notes,
            due: task.due.flatMap { GoogleDate.localDay(fromDue: $0, calendar: calendar) },
            dueHasTime: false,
            listID: list.id,
            listTitle: list.displayTitle,
            priority: 0,
            created: task.updated.flatMap(GoogleDate.parse),
            labels: []
        )
    }
}
