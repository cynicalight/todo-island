import AppKit
import Observation
import TodoIslandCore

enum ExpandTrigger: String, CaseIterable {
    case hover
    case click

    var title: String {
        switch self {
        case .hover: "悬停展开"
        case .click: "点击展开"
        }
    }
}

@MainActor
@Observable
final class AppState {
    private enum Keys {
        static let pinned = "pinnedReminderID"
        static let mode = "activityMode"
        static let shortcut = "shortcut"
        static let expandTrigger = "expandTrigger"
        static let displayID = "displayID"
        static let ocrInterval = "ocrInterval"
        static let taskSource = "taskSourceKind"
        static let islandOffset = "islandOffset"
        static let collapsedWidth = "islandCollapsedWidth"
        static let expandedWidth = "islandExpandedWidth"
        static let showMenuBarIcon = "showMenuBarIcon"
    }

    static let ocrIntervals: [TimeInterval] = [1, 2, 5, 10, 30]

    var isExpanded = false
    var layout = IslandLayout.placeholder
    private(set) var activity = Activity.empty
    private(set) var matchedID: String?
    private(set) var accessibilityTrusted = false
    private(set) var screenCaptureGranted = false
    private(set) var shortcutRegistered = true

    var pinnedID: String? {
        didSet { UserDefaults.standard.set(pinnedID, forKey: Keys.pinned) }
    }

    /// Reminder being edited inline; the panel's Esc handler checks it before collapsing.
    var editingID: String?
    var editingText = ""
    /// Notes draft without the section marker line, which the store keeps first.
    var editingNotes = ""
    /// Row whose due-date popover is open; the panel stays open while it is (see IslandController).
    var duePickerID: String?

    var mode: ActivityMonitor.Mode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Keys.mode)
            monitor.mode = mode
            if mode == .ocr { Permissions.requestScreenCapture() }
        }
    }

    var shortcut: Shortcut {
        didSet {
            if let data = try? JSONEncoder().encode(shortcut) {
                UserDefaults.standard.set(data, forKey: Keys.shortcut)
            }
            registerShortcut()
        }
    }

    var expandTrigger: ExpandTrigger {
        didSet { UserDefaults.standard.set(expandTrigger.rawValue, forKey: Keys.expandTrigger) }
    }

    /// Display UUID the island lives on; nil = the primary display (the one with the menu bar).
    var displayID: String? {
        didSet {
            UserDefaults.standard.set(displayID, forKey: Keys.displayID)
            onDisplayChange?()
        }
    }

    /// Horizontal offset of the island from the screen's center, set by dragging its bar.
    var islandOffset: CGFloat {
        didSet {
            guard islandOffset != oldValue else { return }
            UserDefaults.standard.set(Double(islandOffset), forKey: Keys.islandOffset)
            onDisplayChange?()
        }
    }

    @ObservationIgnored var onWidthChange: (() -> Void)?
    @ObservationIgnored var onWidthPreview: ((Bool, Bool) -> Void)?
    private var widthBeingEdited: Bool?
    var previewingExpandedWidth: Bool { widthBeingEdited == true }

    func setIslandWidth(_ width: CGFloat, expanded: Bool) {
        let range = expanded ? layout.expandedRange : layout.collapsedRange
        let value = min(range.upperBound, max(range.lowerBound, width.rounded()))
        guard value != (expanded ? layout.expandedWidth : layout.collapsedWidth) else { return }
        if expanded { layout.preferredExpanded = value } else { layout.preferredCollapsed = value }
        onWidthChange?()
        // Keyboard and accessibility adjustments need not begin a tracking session.
        if widthBeingEdited == nil { saveIslandWidths() }
    }

    func previewIslandWidth(expanded: Bool, editing: Bool) {
        if editing {
            guard widthBeingEdited == nil else { return }
            widthBeingEdited = expanded
        } else {
            guard widthBeingEdited == expanded else { return }
            widthBeingEdited = nil
            saveIslandWidths()
        }
        onWidthPreview?(expanded, editing)
    }

    func resetIslandWidths() {
        layout.preferredCollapsed = nil
        layout.preferredExpanded = nil
        saveIslandWidths()
        onWidthChange?()
    }

    private func saveIslandWidths() {
        UserDefaults.standard.set(layout.preferredCollapsed.map { Double($0) }, forKey: Keys.collapsedWidth)
        UserDefaults.standard.set(layout.preferredExpanded.map { Double($0) }, forKey: Keys.expandedWidth)
    }

    /// True while the bar is dragged and through the release click, so it neither toggles nor opens settings.
    @ObservationIgnored var isDraggingIsland = false

    var ocrInterval: TimeInterval {
        didSet {
            UserDefaults.standard.set(ocrInterval, forKey: Keys.ocrInterval)
            monitor.ocrInterval = ocrInterval
        }
    }

    /// Where tasks come from. Switching rebuilds the store; each backend keeps its own settings.
    var taskSource: BackendKind {
        didSet {
            guard taskSource != oldValue else { return }
            UserDefaults.standard.set(taskSource.rawValue, forKey: Keys.taskSource)
            rebuildTasks()
        }
    }

    let google: GoogleAccount
    private(set) var tasks: TaskStore

    var showMenuBarIcon: Bool {
        didSet {
            UserDefaults.standard.set(showMenuBarIcon, forKey: Keys.showMenuBarIcon)
            onMenuBarIconChange?()
        }
    }

    @ObservationIgnored var onMenuBarIconChange: (() -> Void)?
    @ObservationIgnored var onDisplayChange: (() -> Void)?
    /// Set by IslandController: typing into a row needs the panel to be key.
    @ObservationIgnored var onBeginEditing: () -> Void = {}
    @ObservationIgnored private var lastPinToggle: (id: TodoItem.ID, pinnedBefore: TodoItem.ID?)?
    @ObservationIgnored private var pendingTitleCopy: DispatchWorkItem?
    /// Set by AppDelegate; the island's gear button calls it (the status item may be hidden by the notch).
    @ObservationIgnored var openSettings: () -> Void = {}
    @ObservationIgnored private var monitor: ActivityMonitor!
    @ObservationIgnored private let matcher = WindowMatcher()
    @ObservationIgnored private var matchTask: Task<Void, Never>?

    init() {
        let defaults = UserDefaults.standard
        let google = GoogleAccount()
        let source = defaults.string(forKey: Keys.taskSource).flatMap(BackendKind.init(rawValue:)) ?? .reminders
        self.google = google
        self.taskSource = source
        self.tasks = Self.makeStore(source, google: google)

        pinnedID = defaults.string(forKey: Keys.pinned)
        mode = defaults.string(forKey: Keys.mode).flatMap(ActivityMonitor.Mode.init(rawValue:)) ?? .window
        shortcut = defaults.data(forKey: Keys.shortcut)
            .flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) } ?? .default
        expandTrigger = defaults.string(forKey: Keys.expandTrigger).flatMap(ExpandTrigger.init(rawValue:)) ?? .hover
        displayID = defaults.string(forKey: Keys.displayID)
        showMenuBarIcon = defaults.bool(forKey: Keys.showMenuBarIcon)
        islandOffset = CGFloat(defaults.double(forKey: Keys.islandOffset))
        ocrInterval = defaults.object(forKey: Keys.ocrInterval) as? Double ?? 1
        layout.preferredCollapsed = (defaults.object(forKey: Keys.collapsedWidth) as? NSNumber).map { CGFloat($0.doubleValue) }
        layout.preferredExpanded = (defaults.object(forKey: Keys.expandedWidth) as? NSNumber).map { CGFloat($0.doubleValue) }
        monitor = ActivityMonitor(mode: mode) { [weak self] activity in
            self?.update(activity: activity)
        }
        monitor.ocrInterval = ocrInterval
    }

    func start() {
        accessibilityTrusted = Permissions.requestAccessibility()
        if mode == .ocr { Permissions.requestScreenCapture() }
        registerShortcut()
        monitor.start()
        startTasks()
    }

    /// Restarts the task store after the source or the Google account changed.
    func rebuildTasks() {
        tasks.stop()
        tasks = Self.makeStore(taskSource, google: google)
        rematch()
        startTasks()
    }

    private func startTasks() {
        let tasks = tasks
        let onChange: () -> Void = { [weak self] in self?.rematch() }
        tasks.onIDChange = { [weak self] old, new in self?.replaceID(old, with: new) }
        Task { await tasks.start(onChange: onChange) }
    }

    /// A just-added item got its backend ID; nil means the add failed and its row is gone.
    private func replaceID(_ old: String, with new: String?) {
        if pinnedID == old { pinnedID = new }
        if duePickerID == old { duePickerID = new }
        guard editingID == old else { return }
        if let new { editingID = new } else { cancelEditing() }
    }

    private static func makeStore(_ kind: BackendKind, google: GoogleAccount) -> TaskStore {
        switch kind {
        case .reminders:
            return TaskStore(backend: EventKitBackend())
        case .googleTasks:
            google.restore()
            return TaskStore(backend: GoogleTasksBackend(tokens: google, transport: URLSessionTransport()))
        }
    }

    // MARK: Shortcut

    /// Releases the global hotkey so the recorder can receive the combination it currently owns.
    func pauseShortcut() {
        HotKey.shared.unregister()
    }

    func registerShortcut() {
        shortcutRegistered = HotKey.shared.register(shortcut)
    }

    // MARK: Derived

    var pinnedItem: TodoItem? { pinnedID.flatMap { id in tasks.items.first { $0.id == id } } }
    var matchedItem: TodoItem? { matchedID.flatMap { id in tasks.items.first { $0.id == id } } }
    /// What the collapsed island calls "current task": an explicit pin wins over auto-matching.
    var focusItem: TodoItem? { pinnedItem ?? matchedItem }

    // MARK: Actions


    func connectGoogle() async {
        await google.connect()
        guard google.isConnected else { return }
        rebuildTasks()
    }

    func disconnectGoogle() {
        google.disconnect()
        guard taskSource == .googleTasks else { return }
        rebuildTasks()
    }
    /// Pin immediately, but wait for a possible double-click before replacing the clipboard.
    func togglePin(_ item: TodoItem, fromRow: Bool = false) {
        pendingTitleCopy?.cancel()
        lastPinToggle = fromRow ? (item.id, pinnedID) : nil
        pinnedID = pinnedID == item.id ? nil : item.id
        guard pinnedID != nil else { return }
        let pasteboard = NSPasteboard.general
        let count = pasteboard.changeCount
        let copy = DispatchWorkItem { [weak self] in
            guard self?.pinnedID == item.id, pasteboard.changeCount == count else { return }
            pasteboard.clearContents()
            pasteboard.setString(item.title, forType: .string)
        }
        if fromRow {
            pendingTitleCopy = copy
            DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: copy)
        } else {
            copy.perform()
        }
    }

    func editFromDoubleClick(_ item: TodoItem) {
        if let toggle = lastPinToggle, toggle.id == item.id {
            pinnedID = toggle.pinnedBefore
        }
        lastPinToggle = nil
        beginEditing(item)
    }

    func complete(_ item: TodoItem) {
        if pinnedID == item.id { pinnedID = nil }
        tasks.complete(item)
    }

    /// Sets (nil clears) the due day and closes the picker.
    func setDue(_ item: TodoItem, to day: Date?) {
        duePickerID = nil
        tasks.setDue(item, to: day)
    }

    func add(title: String) {
        tasks.add(title: title)
    }

    // MARK: Inline edit

    func beginEditing(_ item: TodoItem) {
        guard editingID != item.id else { return }
        pendingTitleCopy?.cancel()
        editingText = item.title
        editingNotes = NoteTags.removing(tasks.sectionTags, from: item.notes) ?? ""
        editingID = item.id
        onBeginEditing()
    }

    /// Saves the drafts; a blank or unchanged edit just ends the edit.
    func commitEditing() {
        guard let id = editingID else { return }
        editingID = nil
        tasks.edit(id, title: editingText, notesBody: editingNotes)
        editingText = ""
        editingNotes = ""
    }

    func cancelEditing() {
        guard editingID != nil else { return }
        editingID = nil
        editingText = ""
        editingNotes = ""
    }

    // MARK: Activity

    private func update(activity new: Activity) {
        let trusted = Permissions.isAccessibilityTrusted
        if trusted != accessibilityTrusted { accessibilityTrusted = trusted }
        let capture = mode == .ocr && Permissions.isScreenCaptureGranted
        if capture != screenCaptureGranted { screenCaptureGranted = capture }
        guard new != activity else { return }
        activity = new
        rematch()
    }

    private func rematch() {
        // The edited item may have been completed or deleted elsewhere.
        if let editingID, !tasks.items.contains(where: { $0.id == editingID }) { cancelEditing() }
        matchTask?.cancel()
        guard !tasks.items.isEmpty, !activity.windowTitle.isEmpty || !activity.ocrLines.isEmpty else {
            if matchedID != nil { matchedID = nil }
            return
        }
        matchTask = Task { [weak self, matcher, activity, items = tasks.items] in
            let id = await matcher.match(activity, items: items)
            guard !Task.isCancelled, let self, id != self.matchedID else { return }
            self.matchedID = id
        }
    }
}

/// Keep natural-language tokenization off the UI thread. Only the latest task list is retained.
private actor WindowMatcher {
    private var candidates: [ActivityMatcher.Candidate] = []

    func match(_ activity: Activity, items: [TodoItem]) -> String? {
        guard !Task.isCancelled else { return nil }
        if !candidates.elementsEqual(items, by: { $0.id == $1.id && $0.title == $1.title }) {
            candidates = items.map { ActivityMatcher.Candidate(id: $0.id, title: $0.title) }
        }
        guard !Task.isCancelled else { return nil }
        return ActivityMatcher.bestMatch(context: activity.matchingContext, candidates: candidates)
    }
}
