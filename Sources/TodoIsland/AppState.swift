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

    @ObservationIgnored var onDisplayChange: (() -> Void)?
    /// Set by IslandController: typing into a row needs the panel to be key.
    @ObservationIgnored var onBeginEditing: () -> Void = {}
    /// The last pin toggle, so a double-click can undo its first click: the pin before it, and the
    /// pasteboard contents its title copy replaced (with the change count right after that copy).
    @ObservationIgnored private var lastPinToggle: (
        id: TodoItem.ID, pinnedBefore: TodoItem.ID?, pasteboard: (items: [NSPasteboardItem], changeCount: Int)?
    )?
    /// Set by AppDelegate; the island's gear button calls it (the status item may be hidden by the notch).
    @ObservationIgnored var openSettings: () -> Void = {}
    @ObservationIgnored private var monitor: ActivityMonitor!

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
        islandOffset = CGFloat(defaults.double(forKey: Keys.islandOffset))
        ocrInterval = defaults.object(forKey: Keys.ocrInterval) as? Double ?? 1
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
    /// Pinning makes the item the focus; its title goes to the clipboard so it can be pasted right away.
    func togglePin(_ item: TodoItem) {
        let before = pinnedID
        pinnedID = pinnedID == item.id ? nil : item.id
        lastPinToggle = (item.id, before, nil)
        guard pinnedID != nil else { return }
        let pasteboard = NSPasteboard.general
        let saved = (pasteboard.pasteboardItems ?? []).map { old in
            let copy = NSPasteboardItem()
            for type in old.types {
                if let data = old.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
        pasteboard.clearContents()
        pasteboard.setString(item.title, forType: .string)
        lastPinToggle?.pasteboard = (saved, pasteboard.changeCount)
    }

    /// The second click of a double-click: undoes the first click's pin toggle and its title copy, then edits.
    func editFromDoubleClick(_ item: TodoItem) {
        if let toggle = lastPinToggle, toggle.id == item.id {
            pinnedID = toggle.pinnedBefore
            // Restore only if nothing else wrote to the pasteboard since the pin copied the title.
            if let saved = toggle.pasteboard, NSPasteboard.general.changeCount == saved.changeCount {
                NSPasteboard.general.clearContents()
                if !saved.items.isEmpty { NSPasteboard.general.writeObjects(saved.items) }
            }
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
        let capture = Permissions.isScreenCaptureGranted
        if capture != screenCaptureGranted { screenCaptureGranted = capture }
        guard new != activity else { return }
        activity = new
        rematch()
    }

    private func rematch() {
        // The edited item may have been completed or deleted elsewhere.
        if let editingID, !tasks.items.contains(where: { $0.id == editingID }) { cancelEditing() }
        let candidates = tasks.items.map { ActivityMatcher.Candidate(id: $0.id, title: $0.title) }
        let id = ActivityMatcher.bestMatch(context: activity.matchingContext, candidates: candidates)
        if id != matchedID { matchedID = id }
    }
}
