import AppKit
import SwiftUI

// KeyablePanel / IslandHostingView adapted from CodeIsland's PanelWindowController
// (https://github.com/wxtsky/CodeIsland), MIT License, Copyright (c) 2026 wxtsky.

private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    /// The island overlaps the menu bar; AppKit would otherwise clamp it below on display changes.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        KeyEquivalents.perform(event) || super.performKeyEquivalent(with: event)
    }
}

/// First click on a non-activating panel fires SwiftUI actions instead of only focusing it.
private final class IslandHostingView<Content: View>: NSHostingView<Content> {
    /// Called for every click with whether it landed in a text field; returning true swallows the click.
    var onMouseDown: ((_ inTextField: Bool) -> Bool)?

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        let inTextField = isInTextField(hitTest(convert(event.locationInWindow, from: nil)))
        if onMouseDown?(inTextField) == true { return }
        super.mouseDown(with: event)
    }

    private func isInTextField(_ view: NSView?) -> Bool {
        var view = view
        while let current = view, current !== self {
            if current is NSTextField || current is NSText { return true }
            view = current.superview
        }
        return false
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the borderless panel pinned to the top-center of the screen. The window is resized
/// to the collapsed bar when idle, so the transparent area never swallows menu-bar clicks.
@MainActor
final class IslandController {
    /// Short dwell before hover opens the island, so sweeping across the menu bar doesn't.
    private static let hoverOpenDelay: TimeInterval = 0.15
    private static let hoverCloseDelay: TimeInterval = 0.35
    /// Extra panel height so the open spring's overshoot isn't clipped.
    private static let overshootSlack: CGFloat = 12

    private let state: AppState
    private var panel: KeyablePanel!
    private var shrinkWork: DispatchWorkItem?
    private var hoverWork: DispatchWorkItem?
    private var fitWork: DispatchWorkItem?
    /// The island's laid-out height, reported by IslandView.
    private var islandHeight: CGFloat = 0
    /// Hover-opened islands close when the pointer leaves; any click inside makes them stay.
    private var openedByHover = false
    private var monitors: [Any] = []

    init(state: AppState) {
        self.state = state
    }

    func show() {
        let panel = KeyablePanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.acceptsMouseMovedEvents = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let host = IslandHostingView(rootView: IslandView(
            state: state,
            onToggle: { [weak self] in self?.toggle() },
            onHover: { [weak self] in self?.hoverChanged($0) },
            onHeightChange: { [weak self] in self?.islandHeightChanged($0) }
        ))
        host.sizingOptions = []
        host.onMouseDown = { [weak self] inTextField in
            guard let self else { return false }
            // Any click inside keeps a hover-opened island open, so typing into a field
            // (e.g. adding several reminders) isn't cut off when the pointer drifts away.
            self.openedByHover = false
            // SwiftUI keeps a text field focused when the click lands on plain content, so a click
            // anywhere else ends the inline edit itself; the click only ends the edit.
            guard !inTextField, self.state.editingID != nil else { return false }
            self.state.commitEditing()
            self.panel.makeFirstResponder(nil)
            return true
        }
        panel.contentView = host
        self.panel = panel

        refreshScreen()
        panel.orderFrontRegardless()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshScreen() }
        }
        state.onDisplayChange = { [weak self] in self?.refreshScreen() }
        state.onBeginEditing = { [weak self] in self?.panel.makeKeyAndOrderFront(nil) }
        installMonitors()
    }

    func toggle() {
        state.isExpanded ? collapse() : expand(byHover: false)
    }

    private func expand(byHover: Bool) {
        shrinkWork?.cancel()
        hoverWork?.cancel()
        fitWork?.cancel()
        openedByHover = byHover
        // Room for the opening content; the island's measured height trims it once the spring settles.
        setFrame(expanded: true, height: state.layout.expandedMaxHeight)
        // Hover must not take key focus from the app the user is typing in.
        if byHover {
            panel.orderFrontRegardless()
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
        withAnimation(IslandAnimation.open) { state.isExpanded = true }
        Task { await state.tasks.reload() }
    }

    func collapse() {
        hoverWork?.cancel()
        fitWork?.cancel()
        guard state.isExpanded else { return }
        state.commitEditing()
        openedByHover = false
        withAnimation(IslandAnimation.close) { state.isExpanded = false }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.state.isExpanded else { return }
            self.setFrame(expanded: false)
        }
        shrinkWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + IslandAnimation.closeSettle, execute: work)
    }

    private func hoverChanged(_ inside: Bool) {
        hoverWork?.cancel()
        hoverWork = nil
        let action: () -> Void
        let delay: TimeInterval
        if inside {
            guard state.expandTrigger == .hover, !state.isExpanded else { return }
            action = { [weak self] in self?.expand(byHover: true) }
            delay = Self.hoverOpenDelay
        } else {
            guard state.isExpanded, openedByHover else { return }
            action = { [weak self] in self?.collapse() }
            delay = Self.hoverCloseDelay
        }
        let work = DispatchWorkItem(block: action)
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Grows the panel at once so growing content is never clipped; shrinks it only after the
    /// spring settles. A panel taller than the island would swallow clicks meant for windows below.
    private func islandHeightChanged(_ height: CGFloat) {
        islandHeight = height
        guard state.isExpanded else { return }
        fitWork?.cancel()
        if fittedHeight > panel.frame.height {
            setFrame(expanded: true)
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.state.isExpanded else { return }
            self.setFrame(expanded: true)
        }
        fitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + IslandAnimation.closeSettle, execute: work)
    }

    private var fittedHeight: CGFloat {
        min(state.layout.expandedMaxHeight, islandHeight + Self.overshootSlack)
    }

    private func refreshScreen() {
        guard let screen = Displays.screen(for: state.displayID) else { return }
        state.layout = IslandLayout(screen: screen)
        setFrame(expanded: state.isExpanded)
    }

    private func setFrame(expanded: Bool, height: CGFloat? = nil) {
        guard let screen = Displays.screen(for: state.displayID) else { return }
        let layout = state.layout
        let width = (expanded ? layout.expandedWidth : layout.collapsedWidth) + 2 * IslandLayout.shoulder
        let height = height ?? (expanded ? fittedHeight : layout.barHeight)
        let frame = NSRect(
            x: screen.frame.midX - width / 2,
            y: screen.frame.maxY - height,
            width: width,
            height: height
        )
        panel.setFrame(frame, display: true)
    }

    private func installMonitors() {
        // Click anywhere outside the island collapses it.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: {
            [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state.isExpanded, !self.panel.frame.contains(NSEvent.mouseLocation) else { return }
                self.collapse()
            }
        }) {
            monitors.append(global)
        }
        // Esc cancels an inline edit first; otherwise it collapses while the panel is key.
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self, event.keyCode == 53, self.state.isExpanded, event.window === self.panel else { return event }
            if self.state.editingID != nil {
                self.state.cancelEditing()
            } else {
                self.collapse()
            }
            return nil
        }) {
            monitors.append(local)
        }
    }
}
