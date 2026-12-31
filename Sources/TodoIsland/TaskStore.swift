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
    }

    /// One refresh per minute: Google Tasks has no change feed, and EventKit also changes behind us.
    static let pollInterval: Duration = .seconds(60)

    let backend: any TaskBackend
    var kind: BackendKind { backend.kind }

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
    /// Placeholder ID → backend ID (nil: the add failed), so state holding the ID can follow it.
    @ObservationIgnored var onIDChange: ((String, String?) -> Void)?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var refreshPending = false
    @ObservationIgnored private var lastRefresh: ContinuousClock.Instant?
    @ObservationIgnored private var stopped = false
    /// Adds still saving: placeholder ID → the save, which yields the backend ID (nil on failure).
    @ObservationIgnored private var pendingAdds: [String: Task<String?, Never>] = [:]
    /// Backend ID → the placeholder ID its row was first drawn under (see `TodoItem.rowID`).
    @ObservationIgnored private var rowIDs: [String: String] = [:]

    init(backend: any TaskBackend) {
        self.backend = backend
        let defaults = UserDefaults.standard
        manualOrder = defaults.stringArray(forKey: Keys.order(backend.kind)) ?? []
        excludedListIDs = Set(defaults.stringArray(forKey: Keys.excluded(backend.kind)) ?? [])
        scope = defaults.string(forKey: Keys.scope).flatMap(TaskScope.init(rawValue:)) ?? .all
    }

    // MARK: Lifecycle

    func start(onChange: @escaping () -> Void) async {
        guard !stopped else { return }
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
        guard !stopped else { return }
        notice = backend.notice
        if access == .granted { await reload() }
        if !stopped { startPolling() }
    }

    func stop() {
        stopped = true
        onChange = nil
        backend.onChange = nil
        pollTask?.cancel()
        pollTask = nil
        refresh?.cancel()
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

    /// A hover crossing or rapid reopen should not start another network/database read.
    func refreshOnOpen() async {
        guard refresh == nil else { return }
        if let lastRefresh, lastRefresh.duration(to: .now) < .seconds(5) { return }
        await reload()
    }

    func reload() async {
        guard !stopped, access == .granted else { return }
        if let refresh {
            // Writes or filter changes during a read require one fresh snapshot afterwards.
            refreshPending = true
            await refresh.value
            return
        }
        let task = Task {
            defer { refresh = nil }
            repeat {
                refreshPending = false
                do {
                    let fetch = try await backend.fetch(excluding: excludedListIDs, needsLabels: !sectionTags.isEmpty)
                    guard !Task.isCancelled else { return }
                    if refreshPending { continue }
                    apply(fetch)
                    lastRefresh = .now
                    if lastError != nil { lastError = nil }
                } catch {
                    if Task.isCancelled { return }
                    lastError = error.localizedDescription
                }
                if notice != backend.notice { notice = backend.notice }
            } while refreshPending
        }
        refresh = task
        await task.value
    }

    private func apply(_ fetch: TaskFetch) {
        let colors = Dictionary(
            uniqueKeysWithValues: fetch.lists.map { ($0.id, Color($0.color ?? ListColor.hashed($0.id))) }
        )
        let updatedLists = fetch.lists.map { TodoList(id: $0.id, title: $0.title, color: colors[$0.id] ?? .gray) }
        if updatedLists != lists { lists = updatedLists }

        let now = Date.now
        var fetched = fetch.tasks
            .filter { !$0.title.isEmpty && scope.includes($0, now: now) }
            .map { TodoItem($0, color: colors[$0.listID] ?? .gray) }
        if !rowIDs.isEmpty {
            for index in fetched.indices {
                if let rowID = rowIDs[fetched[index].id] { fetched[index].rowID = rowID }
            }
        }
        // Rows still saving aren't in any fetch yet.
        let pending = pendingAdds.isEmpty ? [] : items.filter { pendingAdds[$0.id] != nil }
        if !pending.isEmpty { fetched.append(contentsOf: pending) }
        let arranged = arranged(fetched)
        if arranged != items {
            items = arranged
            onChange?()
        }
    }

    /// Sort order, then the drag order, then grouped by section.
    private func arranged(_ items: [TodoItem]) -> [TodoItem] {
        let sorted = ManualOrder.apply(manualOrder, to: items.sorted(by: TodoItem.ordered), id: \.id)
        return TagSections.group(sorted, sections: sectionTags, tags: \.tags).flatMap { $0 }
    }

    // MARK: Writing

    func complete(_ item: TodoItem) {
        items.removeAll { $0.id == item.id }
        manualOrder.removeAll { $0 == item.id }
        rowIDs[item.id] = nil
        onChange?()
        write(item.id) { try await self.backend.complete(id: $0) }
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

        write(id) { try await self.backend.edit(id: $0, title: newTitle, notes: newNotes) }
    }

    /// Sets (nil clears) the due day; the row shows it at once and the backend save runs behind.
    func setDue(_ item: TodoItem, to day: Date?) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let target = day.map { Calendar.current.startOfDay(for: $0) }
        items[index].due = target
        onChange?()
        write(item.id) { try await self.backend.setDue(id: $0, due: target) }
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

    /// Saves the local drag order immediately; only crosses the network when section `#tag` notes changed.
    private func persistMove(id: String, notes: String?) {
        manualOrder = ManualOrder.merge(visible: items.map(\.id), into: manualOrder)
        onChange?()
        guard let notes else { return }
        write(id) { try await self.backend.edit(id: $0, title: nil, notes: notes) }
    }

    /// Draws the new row at once; the backend save (a network round trip for Google Tasks) runs behind it.
    func add(title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, access == .granted else { return }
        guard let listID = backend.newTaskListID else {
            lastError = TaskBackendError.noTaskList.localizedDescription
            return
        }
        // Adds inside the Today / Scheduled scopes are dated today so they stay visible.
        let due = scope == .all ? nil : Calendar.current.startOfDay(for: .now)
        let list = lists.first { $0.id == listID }
        let pendingID = "pending:\(UUID().uuidString)"
        let snapshot = TaskSnapshot(
            id: pendingID, title: trimmed, due: due, listID: listID, listTitle: list?.title ?? "", created: .now
        )
        items = arranged(items + [TodoItem(snapshot, color: list?.color ?? .gray)])
        onChange?()

        let save = Task { () -> String? in
            do {
                let id = try await backend.add(title: trimmed, due: due)
                lastError = nil
                return id
            } catch {
                lastError = error.localizedDescription
                return nil
            }
        }
        pendingAdds[pendingID] = save
        Task {
            let id = await save.value
            pendingAdds[pendingID] = nil
            if resolve(pendingID, as: id) { await reload() }
        }
    }

    /// Swaps a placeholder for its backend ID, or drops it when the save failed. False when there is
    /// nothing to refresh: the save failed, or the row was completed meanwhile (that write reloads).
    private func resolve(_ pendingID: String, as id: String?) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == pendingID }) else { return false }
        // A fetch can already have brought the saved task in.
        if let id, !items.contains(where: { $0.id == id }) {
            items[index].id = id
            rowIDs[id] = pendingID
            if let order = manualOrder.firstIndex(of: pendingID) { manualOrder[order] = id }
        } else {
            items.remove(at: index)
            manualOrder.removeAll { $0 == pendingID }
        }
        onIDChange?(pendingID, id)
        onChange?()
        return id != nil
    }

    /// Runs a backend write once `id` has a backend ID (right away, or after its add saves), then reloads.
    private func write(_ id: String, _ body: @escaping (String) async throws -> Void) {
        let save = pendingAdds[id]
        Task {
            guard let target = save == nil ? id : await save?.value else { return }
            do {
                try await body(target)
                lastError = nil
            } catch {
                lastError = error.localizedDescription
            }
            await reload()
        }
    }
}
