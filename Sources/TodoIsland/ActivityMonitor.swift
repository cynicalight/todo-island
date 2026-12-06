import AppKit
import ApplicationServices

struct Activity: Equatable {
    var appName: String
    var bundlePath: String?
    var pid: pid_t
    var windowTitle: String
    var ocrLines: [String]

    static let empty = Activity(appName: "", bundlePath: nil, pid: 0, windowTitle: "", ocrLines: [])

    var isEmpty: Bool { appName.isEmpty }

    /// Short human description shown in the island.
    var detail: String {
        if !windowTitle.isEmpty { return windowTitle }
        return ocrLines.first ?? ""
    }

    var matchingContext: String {
        ([windowTitle] + ocrLines).joined(separator: "\n")
    }
}

/// Samples the frontmost app once per second: app + focused window title (Accessibility),
/// plus on-screen text via OCR when that mode is on.
@MainActor
final class ActivityMonitor {
    enum Mode: String, CaseIterable {
        case window
        case ocr

        var title: String {
            switch self {
            case .window: "应用 + 窗口标题"
            case .ocr: "OCR 屏幕文字"
            }
        }
    }

    var mode: Mode {
        didSet { if mode == .window { ocrLines = [] } }
    }

    private let onUpdate: (Activity) -> Void
    private var timer: Timer?
    private var ocrTask: Task<Void, Never>?
    private var ocrLines: [String] = []
    private var lastOCRStart = Date.distantPast
    /// Seconds between OCR passes; the window title is still sampled every second.
    var ocrInterval: TimeInterval = 1
    private var ocrPid: pid_t = 0
    private var current = Activity.empty

    init(mode: Mode, onUpdate: @escaping (Activity) -> Void) {
        self.mode = mode
        self.onUpdate = onUpdate
    }

    func start() {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    private func tick() {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != getpid() else { return }
        let pid = app.processIdentifier
        if pid != ocrPid { ocrLines = [] }
        current = Activity(
            appName: app.localizedName ?? app.bundleIdentifier ?? "",
            bundlePath: app.bundleURL?.path,
            pid: pid,
            windowTitle: Self.focusedWindowTitle(pid: pid) ?? "",
            ocrLines: ocrLines
        )
        onUpdate(current)

        guard mode == .ocr, ocrTask == nil, Permissions.isScreenCaptureGranted,
              Date().timeIntervalSince(lastOCRStart) >= ocrInterval - 0.1 else { return }
        lastOCRStart = Date()
        ocrTask = Task { [weak self] in
            let lines = await ScreenOCR.recognizeFrontWindow(pid: pid)
            guard let self else { return }
            self.ocrTask = nil
            guard self.mode == .ocr, self.current.pid == pid, let lines else { return }
            self.ocrPid = pid
            self.ocrLines = lines
            self.current.ocrLines = lines
            self.onUpdate(self.current)
        }
    }

    private static func focusedWindowTitle(pid: pid_t) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        var title: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success
        else { return nil }
        return (title as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
