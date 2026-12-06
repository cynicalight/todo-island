import Observation
import SwiftUI
import TodoIslandCore

/// Backend-agnostic task list: sections, scope, list selection and local ordering live here; the
/// backend only fetches and writes tasks.
@MainActor
@Observable
final class TaskStore {
    private enum Keys {
        static let sections = "taskSource.sections"
        static let scope = "taskSource.scope"
        static func excluded(_ kind: BackendKind) -> String { "taskSource.excluded.\(kind.rawValue)" }
        static func order(_ kind: BackendKind) -> String { "taskSource.order.\(kind.rawValue)" }
        static func syncOrder(_ kind: BackendKind) -> String { "taskSource.syncOrder.\(kind.rawValue)" }
    }

    /// One refresh per minute: Google Tasks has no change feed, and EventKit also changes behind us.
    static let pollInterval: Duration = .seconds(60)

    let backend: any TaskBackend
    var kind: BackendKind { backend.kind }
    /// The backend writes the order itself (Reminders' priority), so the local list isn't used.
    var canSyncOrder: Bool { backend.supportsPriorityOrder }

    /// Grouped by section when `sectionTags` is set: items of one section are contiguous, in section order.
    private(set) var items: [TodoItem] = []
    private(set) var lists: [TodoList] = []
    private(set) var access: BackendAccess = .unknown
    private(set) var lastError: String?
    private(set) var notice: BackendNotice?

    /// Section tags in display order; empty = one flat list. Untagged items go to the last section.
    var sectionTags: [String] = UserDefaults.standard.stringArray(forKey: Keys.sections) ?? ["ongoing", "todo"] {
        didSet {
            guard sectionTags != oldValue else { return }
            UserDefaults.standard.set(sectionTags, forKey: Keys.sections)
            Task { await reload() }
        }
    }

    /// Contiguous `items` ranges per section (empty ones included); one untitled section without sections.
    var sections: [TodoSection] {
        guard !sectionTags.isEmpty else { return [TodoSection(title: nil, range: items.indices)] }
        var result: [TodoSection] = []
        var start = 0
        for (index, tag) in sectionTags.enumerated() {
            var end = start
            while end < items.count, TagSections.section(for: items[end].tags, in: sectionTags) == index { end += 1 }
            result.append(TodoSection(title: tag, range: start..<end))
            start = end
        }
        return result
    }

    /// Writes the drag order into the backend's own order where it has one.
    var syncsOrderToPriority: Bool {
        didSet {
            guard syncsOrderToPriority != oldValue else { return }
            UserDefaults.standard.set(syncsOrderToPriority, forKey: Keys.syncOrder(kind))
            Task { await reload() }
        }
    }

    /// Drag-to-reorder result; IDs not in it fall back to `TodoItem.ordered` after the ordered ones.
    @ObservationIgnored private var manualOrder: [String] {
        didSet { UserDefaults.standard.set(manualOrder, forKey: Keys.order(kind)) }
    }

    /// Hidden lists are stored as exclusions so newly created lists show up by default.
    var excludedListIDs: Set<String> {
        didSet {
            guard excludedListIDs != oldValue else { return }
            UserDefaults.standard.set(Array(excludedListIDs), forKey: Keys.excluded(kind))
            Task { await reload() }
        }
    }

    var scope: TaskScope {
        didSet {
            guard scope != oldValue else { return }
            UserDefaults.standard.set(scope.rawValue, forKey: Keys.scope)
            Task { await reload() }
        }
    }

    @ObservationIgnored private var onChange: (() -> Void)?
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    init(backend: any TaskBackend) {
        self.backend = backend
        let defaults = UserDefaults.standard
        manualOrder = defaults.stringArray(forKey: Keys.order(backend.kind)) ?? []
        syncsOrderToPriority = defaults.object(forKey: Keys.syncOrder(backend.kind)) as? Bool
            ?? backend.supportsPriorityOrder
        excludedListIDs = Set(defaults.stringArray(forKey: Keys.excluded(backend.kind)) ?? [])
        scope = defaults.string(forKey: Keys.scope).flatMap(TaskScope.init(rawValue:)) ?? .all
    }

    private var syncsOrder: Bool { syncsOrderToPriority && canSyncOrder }

    // MARK: Lifecycle

    func start(onChange: @escaping () -> Void) async {
        self.onChange = onChange
        backend.onChange = { [weak self] in
            guard let self else { return }
            Task { await self.reload() }
        }
        do {
            access = try await backend.start()
        } catch {
            access = .denied
            lastError = error.localizedDescription
        }
        notice = backend.notice
        if access == .granted { await reload() }
        startPolling()
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func startPolling() {
        guard pollTask == nil, kind == .googleTasks else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pollInterval)
                guard let self, !Task.isCancelled else { return }
                await self.reload()
            }
        }
    }

    // MARK: Reading

    func reload() async {
        guard access == .granted else { return }
        let excluded = excludedListIDs
        do {
            let fetch = try await backend.fetch(excluding: excluded, needsLabels: !sectionTags.isEmpty)
            apply(fetch)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        notice = backend.notice
        onChange?()
    }

    private func apply(_ fetch: TaskFetch) {
        let colors = Dictionary(
            uniqueKeysWithValues: fetch.lists.map { ($0.id, Color($0.color ?? ListColor.hashed($0.id))) }
        )
        let updatedLists = fetch.lists.map { TodoList(id: $0.id, title: $0.title, color: colors[$0.id] ?? .gray) }
        if updatedLists != lists { lists = updatedLists }

        let now = Date.now
        let filtered = fetch.tasks
            .filter { !$0.title.isEmpty && scope.includes($0, now: now) }
            .map { TodoItem($0, color: colors[$0.listID] ?? .gray) }
        // With the backend carrying the order, the local list would fight it.
        let sorted = syncsOrder
            ? filtered.sorted(by: TodoItem.orderedByPriority)
            : ManualOrder.apply(manualOrder, to: filtered.sorted(by: TodoItem.ordered), id: \.id)
        let grouped = TagSections.group(sorted, sections: sectionTags, tags: \.tags).flatMap { $0 }
        if grouped != items { items = grouped }
    }

    // MARK: Writing

    func complete(_ item: TodoItem) {
        items.removeAll { $0.id == item.id }
        manualOrder.removeAll { $0 == item.id }
        onChange?()
        Task {
            do {
                try await backend.complete(id: item.id)
                lastError = nil
            } catch {
                lastError = error.localizedDescription
            }
            await reload()
        }
    }

    /// Saves an inline edit of the title and the notes body (the notes minus the section marker,
    /// which stays on the first line). A blank title, or text equal to the current one, is left alone.
    func edit(_ id: String, title: String, notesBody: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let current = items[index]
        let newTitle = ReminderTitle.edited(title, original: current.title)
        let oldBody = NoteTags.composing(marker: nil, body: NoteTags.removing(sectionTags, from: current.notes))
        let bodyChanged = NoteTags.composing(marker: nil, body: notesBody) != oldBody
        guard newTitle != nil || bodyChanged else { return }

        var newNotes: String?
        if bodyChanged {
            let marker = NoteTags.sectionMarker(in: current.notes, sections: sectionTags)
            // "" (not nil) tells the backend to clear the notes.
            newNotes = NoteTags.composing(marker: marker, body: notesBody) ?? ""
        }
        var edited = current
        if let newTitle { edited.title = newTitle }
        if let newNotes { edited.notes = newNotes.isEmpty ? nil : newNotes }
        items[index] = edited
        onChange?()

        Task {
            do {
                try await backend.edit(id: id, title: newTitle, notes: newNotes)
                lastError = nil
            } catch {
                lastError = error.localizedDescription
            }
            await reload()
        }
    }

    /// Moves `id` to `position` among section `sectionIndex`'s items (counted after the move) and
    /// saves the order. Crossing sections rewrites the `#tag` marker in the notes, because neither
    /// backend can write its own tags from the island.
    func move(_ id: String, toSection sectionIndex: Int, position: Int) {
        let sections = self.sections
        guard let source = items.firstIndex(where: { $0.id == id }),
              let from = sections.firstIndex(where: { $0.range.contains(source) }),
              sections.indices.contains(sectionIndex) else { return }
        let range = sections[sectionIndex].range
        let lower = range.lowerBound - (sectionIndex > from ? 1 : 0)
        let count = range.count - (sectionIndex == from ? 1 : 0)
        let target = lower + min(max(position, 0), count)
        guard sectionIndex != from || target != source else { return }

        var moved = items[source]
        var notesEdit: String?
        if sectionIndex != from {
            // The last section collects everything unmatched, so it needs no marker.
            let tag = sectionIndex == sectionTags.count - 1 ? nil : sectionTags[sectionIndex]
            let notes = NoteTags.moving(moved.notes, to: tag, sections: sectionTags)
            guard TagSections.section(for: moved.labels + NoteTags.tags(in: notes), in: sectionTags) == sectionIndex else {
                lastError = "“\(moved.title)”带有分区标签，要先去掉它才能换分区"
                return
            }
            notesEdit = notes ?? ""
            moved.notes = notes
        }
        items.remove(at: source)
        items.insert(moved, at: target)
        persistMove(id: id, notes: notesEdit)
    }

    /// Saves the moved item's notes and the new order — every visible rank as its priority (1…9)
    /// when the backend carries the order, otherwise the local list.
    private func persistMove(id: String, notes: String?) {
        let ordered = items
        Task {
            do {
                if let notes { try await backend.edit(id: id, title: nil, notes: notes) }
                if syncsOrder {
                    let assignments = zip(ordered.map(\.id), OrderPriority.priorities(ordered.count)).map {
                        PriorityAssignment(id: $0.0, priority: $0.1)
                    }
                    try await backend.applyOrder(assignments)
                    if !manualOrder.isEmpty { manualOrder = [] }
                } else {
                    manualOrder = ManualOrder.merge(visible: ordered.map(\.id), into: manualOrder)
                }
                lastError = nil
            } catch {
                lastError = error.localizedDescription
            }
            await reload()
        }
    }

    func add(title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, access == .granted else { return }
        // Adds inside the Today / Scheduled scopes are dated today so they stay visible.
        let due = scope == .all ? nil : Calendar.current.startOfDay(for: .now)
        Task {
            do {
                try await backend.add(title: trimmed, due: due)
                lastError = nil
            } catch {
                lastError = error.localizedDescription
            }
            await reload()
        }
    }
}
