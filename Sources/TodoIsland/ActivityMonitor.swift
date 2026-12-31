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
        didSet {
            guard mode != oldValue else { return }
            invalidateSample()
        }
    }

    /// Seconds between OCR passes; the window title is still sampled every second.
    var ocrInterval: TimeInterval = 1

    private enum PauseReason: Hashable, Sendable { case systemSleep, displaySleep, inactiveSession, locked }

    private static let timerTolerance: TimeInterval = 0.2
    private let onUpdate: (Activity) -> Void
    private let sampleQueue = DispatchQueue(label: "TodoIsland.activity", qos: .utility)
    private var observations: [(NotificationCenter, NSObjectProtocol)] = []
    private var pauseReasons: Set<PauseReason> = []
    private var timer: Timer?
    private var isSampling = false
    private var sampleGeneration: UInt64 = 0
    private var windowID: CGWindowID?
    private var ocrTask: Task<Void, Never>?
    private var lastOCRSample: ContinuousClock.Instant?
    private var current = Activity.empty

    init(mode: Mode, onUpdate: @escaping (Activity) -> Void) {
        self.mode = mode
        self.onUpdate = onUpdate
    }

    deinit {
        timer?.invalidate()
        ocrTask?.cancel()
        for (center, token) in observations { center.removeObserver(token) }
    }

    func start() {
        guard observations.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(NSWorkspace.didActivateApplicationNotification, on: workspace) { $0.invalidateSample() }
        observePause(.systemSleep, from: NSWorkspace.willSleepNotification, until: NSWorkspace.didWakeNotification, on: workspace)
        observePause(.displaySleep, from: NSWorkspace.screensDidSleepNotification, until: NSWorkspace.screensDidWakeNotification, on: workspace)
        observePause(.inactiveSession, from: NSWorkspace.sessionDidResignActiveNotification, until: NSWorkspace.sessionDidBecomeActiveNotification, on: workspace)
        // A screen can be locked while its display is still awake and its session is on console.
        observePause(.locked, from: .init("com.apple.screenIsLocked"), until: .init("com.apple.screenIsUnlocked"), on: DistributedNotificationCenter.default())
        startTimer()
    }

    private func observe(
        _ name: Notification.Name,
        on center: NotificationCenter,
        action: @escaping @MainActor @Sendable (ActivityMonitor) -> Void
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { action(self) }
            }
        }
        observations.append((center, token))
    }

    private func observePause(_ reason: PauseReason, from pause: Notification.Name, until resume: Notification.Name, on center: NotificationCenter) {
        observe(pause, on: center) {
            guard $0.pauseReasons.insert(reason).inserted, $0.pauseReasons.count == 1 else { return }
            $0.timer?.invalidate()
            $0.timer = nil
            $0.invalidateSample()
        }
        observe(resume, on: center) {
            $0.pauseReasons.remove(reason)
            $0.startTimer()
        }
    }

    private func startTimer() {
        guard pauseReasons.isEmpty, timer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = Self.timerTolerance
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    private func invalidateSample() {
        sampleGeneration &+= 1
        windowID = nil
        discardOCR()
    }

    private func discardOCR() {
        ocrTask?.cancel()
        current.ocrLines = []
    }

    private func tick() {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else {
            // Keep the last external app in the island, but don't sample our settings or overlay.
            onUpdate(current)
            return
        }
        let pid = app.processIdentifier
        if current.pid != pid {
            invalidateSample()
            current = Activity(
                appName: app.localizedName ?? app.bundleIdentifier ?? "",
                bundlePath: app.bundleURL?.path,
                pid: pid,
                windowTitle: "",
                ocrLines: []
            )
        }
        // A slow app gets at most one outstanding sample. The periodic callback also refreshes permissions.
        guard !isSampling else {
            onUpdate(current)
            return
        }
        isSampling = true
        let generation = sampleGeneration
        let sampledAt = ContinuousClock.Instant.now
        let includeOCR = mode == .ocr
        sampleQueue.async { [weak self] in
            let title = Self.focusedWindowTitle(pid: pid)
            let id = includeOCR && Permissions.isScreenCaptureGranted ? ScreenOCR.frontWindowID(pid: pid) : nil
            DispatchQueue.main.async { [weak self] in
                self?.finishSample(pid: pid, generation: generation, sampledAt: sampledAt, title: title, windowID: id)
            }
        }
    }

    private func finishSample(
        pid: pid_t,
        generation: UInt64,
        sampledAt: ContinuousClock.Instant,
        title: String,
        windowID id: CGWindowID?
    ) {
        isSampling = false
        guard generation == sampleGeneration, isFrontmost(pid) else { return }
        if id != windowID || title != current.windowTitle { discardOCR() }
        windowID = id
        current.windowTitle = title
        onUpdate(current)

        // Measure from the sampling tick, not from the variable AX response time.
        guard generation == sampleGeneration, let id, ocrTask == nil,
              lastOCRSample.map({ $0.duration(to: sampledAt) >= .seconds(ocrInterval - Self.timerTolerance) }) ?? true
        else { return }
        lastOCRSample = sampledAt
        ocrTask = Task(priority: .utility) { [weak self] in
            let lines = await ScreenOCR.recognizeWindow(id, pid: pid) { [weak self] in
                self?.isFrontmost(pid) == true
            }
            guard let self else { return }
            self.ocrTask = nil
            guard !Task.isCancelled, let lines, lines != self.current.ocrLines,
                  self.isFrontmost(pid), Permissions.isScreenCaptureGranted else { return }
            self.current.ocrLines = lines
            self.onUpdate(self.current)
        }
    }

    private func isFrontmost(_ pid: pid_t) -> Bool {
        pauseReasons.isEmpty && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }

    private nonisolated static func focusedWindowTitle(pid: pid_t) -> String {
        guard AXIsProcessTrusted() else { return "" }
        let timeout: Float = 0.2
        let app = AXUIElementCreateApplication(pid)
        guard AXUIElementSetMessagingTimeout(app, timeout) == .success else { return "" }
        let attribute = kAXFocusedWindowAttribute as CFString
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, attribute, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return "" }
        let window = focused as! AXUIElement
        var value: CFTypeRef?
        guard AXUIElementSetMessagingTimeout(window, timeout) == .success,
              AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &value) == .success,
              let title = value as? String, !title.isEmpty else { return "" }
        // Focus can change within the same app while it answers the title request.
        var latest: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, attribute, &latest) == .success,
              let latest, CFEqual(focused, latest) else { return "" }
        return title.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
