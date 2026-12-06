import AppKit
import ApplicationServices

enum Permissions {
    static var isAccessibilityTrusted: Bool { AXIsProcessTrusted() }
    static var isScreenCaptureGranted: Bool { CGPreflightScreenCaptureAccess() }

    /// Prompts once if not yet trusted; returns current status.
    @discardableResult
    static func requestAccessibility() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func requestScreenCapture() {
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
    }

    enum Pane: String {
        case accessibility = "Privacy_Accessibility"
        case screenCapture = "Privacy_ScreenCapture"
        case reminders = "Privacy_Reminders"
        case fullDiskAccess = "Privacy_AllFiles"
    }

    /// Full Disk Access has no request prompt and doesn't list apps by itself: open the pane and
    /// show this .app in Finder so it can be dragged into the list (or added with +).
    static func requestFullDiskAccess() {
        open(.fullDiskAccess)
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    static func open(_ pane: Pane) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openRemindersApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.reminders") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }
}
