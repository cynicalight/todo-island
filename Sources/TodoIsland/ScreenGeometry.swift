import AppKit

/// Island geometry for one screen. Notch detection follows CodeIsland's ScreenDetector.
struct IslandLayout: Equatable {
    var hasNotch: Bool
    var barHeight: CGFloat
    var notchWidth: CGFloat
    /// The expanded island grows with its content up to this height (bar included).
    var expandedMaxHeight: CGFloat

    static let wingWidth: CGFloat = 136
    static let flatBarWidth: CGFloat = 380
    static let expandedContentWidth: CGFloat = 440
    /// Room on each side for NotchPanelShape's top "wings", which draw outside its rect.
    static let shoulder: CGFloat = 16

    static let placeholder = IslandLayout(hasNotch: false, barHeight: 24, notchWidth: 0, expandedMaxHeight: 580)
    static let maxHeightFraction: CGFloat = 0.8

    var collapsedWidth: CGFloat { hasNotch ? notchWidth + 2 * Self.wingWidth : Self.flatBarWidth }
    var expandedWidth: CGFloat { max(Self.expandedContentWidth, collapsedWidth) }

    init(hasNotch: Bool, barHeight: CGFloat, notchWidth: CGFloat, expandedMaxHeight: CGFloat) {
        self.hasNotch = hasNotch
        self.barHeight = barHeight
        self.notchWidth = notchWidth
        self.expandedMaxHeight = expandedMaxHeight
    }

    init(screen: NSScreen) {
        let left = screen.auxiliaryTopLeftArea?.width ?? 0
        let right = screen.auxiliaryTopRightArea?.width ?? 0
        hasNotch = left > 0 || right > 0
        notchWidth = hasNotch ? screen.frame.width - left - right : 0
        expandedMaxHeight = (screen.frame.height * Self.maxHeightFraction).rounded(.down)
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        if screen.safeAreaInsets.top > 0 {
            barHeight = screen.safeAreaInsets.top
        } else {
            barHeight = menuBar > 5 ? menuBar : 24
        }
    }
}

/// Connected displays, identified by a UUID that survives reconnects and rearrangement.
enum Displays {
    struct Display: Identifiable, Hashable {
        let id: String
        let name: String
    }

    static var all: [Display] {
        NSScreen.screens.compactMap { screen in
            uuid(of: screen).map { Display(id: $0, name: screen.localizedName) }
        }
    }

    /// The chosen display if connected, otherwise the primary display (the one with the menu bar).
    static func screen(for displayID: String?) -> NSScreen? {
        if let displayID, let screen = NSScreen.screens.first(where: { uuid(of: $0) == displayID }) {
            return screen
        }
        return NSScreen.screens.first ?? NSScreen.main
    }

    static func uuid(of screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }
}
