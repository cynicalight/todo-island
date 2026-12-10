import Foundation

/// One task as a backend hands it over: no colors, no sections, no ordering policy.
/// The app layer adds those, so every backend (EventKit, Google Tasks) only has to map its own model.
public struct TaskSnapshot: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var notes: String?
    /// A due date at the start of the day; backends that can't store a time (Google Tasks) always
    /// report `dueHasTime == false`.
    public var due: Date?
    public var dueHasTime: Bool
    public var listID: String
    public var listTitle: String
    /// 1 (high) … 9 (low); 0 = unset. Backends without priorities always report 0.
    public var priority: Int
    public var created: Date?
    /// Tags the backend itself knows: Reminders' real tags. Google Tasks has none, so section
    /// `#tags` come from the notes instead.
    public var labels: [String]

    public init(
        id: String, title: String, notes: String? = nil, due: Date? = nil, dueHasTime: Bool = false,
        listID: String, listTitle: String, priority: Int = 0, created: Date? = nil, labels: [String] = []
    ) {
        self.id = id
        self.title = title
        self.notes = notes
        self.due = due
        self.dueHasTime = dueHasTime
        self.listID = listID
        self.listTitle = listTitle
        self.priority = priority
        self.created = created
        self.labels = labels
    }
}

public struct TaskListSnapshot: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// nil for backends without list colors; the app then uses `ListPalette`.
    public var color: ListColor?

    public init(id: String, title: String, color: ListColor? = nil) {
        self.id = id
        self.title = title
        self.color = color
    }
}

/// sRGB components in 0…1, kept free of SwiftUI/AppKit so color rules can be tested.
public struct ListColor: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// A stable color for a list that has none: FNV-1a over the id, so it never changes between
    /// launches (`Hasher` is seeded per process and would).
    public static func hashed(_ seed: String) -> ListColor {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        // Finalize so IDs sharing base64 length/padding suffixes still spread evenly in hue.
        hash ^= hash >> 33
        hash = hash &* 0xff51_afd7_ed55_8ccd
        hash ^= hash >> 33
        hash = hash &* 0xc4ce_b9fe_1a85_ec53
        hash ^= hash >> 33
        let hue = Double(hash % 360) / 360
        let saturation = 0.52 + Double((hash >> 9) % 22) / 100
        return hsb(hue: hue, saturation: saturation, value: 0.85)
    }

    public static func hsb(hue: Double, saturation: Double, value: Double, alpha: Double = 1) -> ListColor {
        let sector = (hue - hue.rounded(.down)) * 6
        let index = Int(sector) % 6
        let fraction = sector - sector.rounded(.down)
        let p = value * (1 - saturation)
        let q = value * (1 - saturation * fraction)
        let t = value * (1 - saturation * (1 - fraction))
        let rgb: (Double, Double, Double)
        switch index {
        case 0: rgb = (value, t, p)
        case 1: rgb = (q, value, p)
        case 2: rgb = (p, value, t)
        case 3: rgb = (p, q, value)
        case 4: rgb = (t, p, value)
        default: rgb = (value, p, q)
        }
        return ListColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: alpha)
    }
}

public enum BackendKind: String, CaseIterable, Sendable {
    case reminders
    case googleTasks

    public var title: String {
        switch self {
        case .reminders: "提醒事项"
        case .googleTasks: "Google Tasks"
        }
    }
}

/// Whether the backend can be read at all. Google Tasks reports `denied` until an account is connected.
public enum BackendAccess: Equatable, Sendable {
    case unknown
    case granted
    case denied
}

/// A backend-specific fix the Settings window offers next to the list of tasks.
public enum BackendNotice: Equatable, Sendable {
    /// Reminders' real tags live in its private database and need Full Disk Access.
    case remindersTagsNeedFullDiskAccess
}

public struct TaskFetch: Equatable, Sendable {
    public var lists: [TaskListSnapshot]
    public var tasks: [TaskSnapshot]

    public init(lists: [TaskListSnapshot], tasks: [TaskSnapshot]) {
        self.lists = lists
        self.tasks = tasks
    }
}

/// What the island needs from a task backend. Implemented by EventKit (the app) and Google Tasks
/// (this module), so the store, sections and ordering stay backend-agnostic.
@MainActor
public protocol TaskBackend: AnyObject {
    var kind: BackendKind { get }
    /// Known lists after the last fetch.
    var lists: [TaskListSnapshot] { get }
    var notice: BackendNotice? { get }
    /// Called when the backend changes on its own (EventKit notifications).
    var onChange: (() -> Void)? { get set }

    /// Requests whatever access the backend needs and registers change notifications.
    func start() async throws -> BackendAccess
    /// All lists plus the tasks of those not in `excluding`. `needsLabels` asks for backend-known
    /// tags (Reminders' real tags, which need Full Disk Access); it stays false until sections are used.
    func fetch(excluding excluded: Set<String>, needsLabels: Bool) async throws -> TaskFetch
    func complete(id: String) async throws
    /// Fields left nil are not touched; an empty `notes` clears the notes.
    func edit(id: String, title: String?, notes: String?) async throws
    /// Sets (nil clears) the day a task is due; a start-of-day local date. Backends that can't
    /// store a time keep writing only the date.
    func setDue(id: String, due: Date?) async throws

    /// The list `add` saves into; nil when there is none. Lets the store draw the new row before the save.
    var newTaskListID: String? { get }
    /// Returns the new task's ID.
    func add(title: String, due: Date?) async throws -> String
}

public enum TaskBackendError: LocalizedError, Equatable {
    case unauthorized
    case noTaskList
    case http(Int, String)
    case malformedID(String)
    case emptyEdit
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .unauthorized: "Google Tasks 未授权，请在设置里重新连接"
        case .noTaskList: "没有可添加任务的列表"
        case let .http(status, message): "Google Tasks 返回 \(status)：\(message)"
        case let .malformedID(id): "无法识别的任务 ID：\(id)"
        case .emptyEdit: "没有要修改的字段"
        case .invalidResponse: "Google Tasks 返回了无法解析的响应"
        }
    }
}
