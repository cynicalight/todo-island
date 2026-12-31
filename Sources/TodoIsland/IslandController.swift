import AppKit
import SwiftUI

// KeyablePanel / IslandHostingView adapted from CodeIsland's PanelWindowController
// (https://github.com/wxtsky/CodeIsland), MIT License, Copyright (c) 2026 wxtsky.

private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    /// The island overlaps the menu bar; AppKit would otherwise clamp it below on display changes.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let editor = firstResponder as? TaskTextView,
           event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "c" {
            editor.copy(nil)
            return true
        }
        return KeyEquivalents.perform(event) || super.performKeyEquivalent(with: event)
    }
    /// Shift-Return adds a line in any text field instead of submitting it.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown,
           event.keyCode == 36 || event.keyCode == 76, // Return, keypad Enter
           event.modifierFlags.intersection([.command, .shift, .option, .control]) == .shift,
           let editor = firstResponder as? NSTextView, !editor.hasMarkedText() {
            editor.insertNewlineIgnoringFieldEditor(nil)
            return
        }
        super.sendEvent(event)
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
    /// Pointer travel before a press on the bar becomes a drag instead of a click.
    private static let dragThreshold: CGFloat = 5
    /// A drop this close to the screen's center snaps back onto the notch.
    private static let centerSnap: CGFloat = 12

    private let state: AppState
    private var panel: KeyablePanel!
    private var shrinkWork: DispatchWorkItem?
    private var hoverWork: DispatchWorkItem?
    private var fitWork: DispatchWorkItem?
    /// The island's laid-out height, reported by IslandView.
    private var islandHeight: CGFloat = 0
    /// Hover-opened islands close when the pointer leaves; any click inside makes them stay.
    private var openedByHover = false
    private var expansionBeforePreview: Bool?
    private var activeScreen: NSScreen?
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var monitors: [Any] = []
    /// Pointer x and island offset when the bar was pressed; nil when no press is tracked.
    private var dragStart: (mouseX: CGFloat, offset: CGFloat)?
    /// The live drop position must survive a content-height change before mouse-up.
    private var dragOffset: CGFloat?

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
            onToggle: { [weak self] in
                guard let self, !self.state.isDraggingIsland else { return }
                self.toggle()
            },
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
        // A move after mouse-up doesn't change the content height, so no layout callback
        // would otherwise put the floating panel back on the display edge.
        NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.alignPanel() }
        }
        state.onDisplayChange = { [weak self] in self?.refreshScreen() }
        state.onWidthChange = { [weak self] in
            guard let self else { return }
            self.setFrame(expanded: self.state.isExpanded, height: self.panel.frame.height)
        }
        state.onWidthPreview = { [weak self] in self?.previewWidth(expanded: $0, editing: $1) }
        state.onBeginEditing = { [weak self] in self?.panel.makeKeyAndOrderFront(nil) }
        installMonitors()
    }

    func toggle() {
        guard expansionBeforePreview == nil else { return }
        state.isExpanded ? collapse() : expand(byHover: false)
    }

    /// Show the actual surface without stealing the slider's focus or triggering a fetch.
    private func previewWidth(expanded: Bool, editing: Bool) {
        hoverWork?.cancel()
        fitWork?.cancel()
        shrinkWork?.cancel()
        let target: Bool
        if editing {
            expansionBeforePreview = state.isExpanded
            panel.ignoresMouseEvents = true
            target = expanded
        } else {
            guard let previous = expansionBeforePreview else { return }
            expansionBeforePreview = nil
            panel.ignoresMouseEvents = false
            target = previous
        }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if state.isExpanded != target {
                state.isExpanded = target
                setFrame(expanded: target, height: target ? state.layout.expandedMaxHeight : nil)
            } else {
                setFrame(expanded: target)
            }
        }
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
        withAnimation(reduceMotion ? nil : IslandAnimation.open) { state.isExpanded = true }
        Task { await state.tasks.refreshOnOpen() }
    }

    func collapse() {
        hoverWork?.cancel()
        fitWork?.cancel()
        guard state.isExpanded else { return }
        state.commitEditing()
        openedByHover = false
        state.duePickerID = nil
        if reduceMotion {
            state.isExpanded = false
            setFrame(expanded: false)
            return
        }
        withAnimation(IslandAnimation.close) { state.isExpanded = false }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.state.isExpanded else { return }
            self.setFrame(expanded: false)
        }
        shrinkWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + IslandAnimation.closeSettle, execute: work)
    }

    private func hoverChanged(_ inside: Bool) {
        guard expansionBeforePreview == nil, !state.isDraggingIsland else { return }
        hoverWork?.cancel()
        hoverWork = nil
        let action: () -> Void
        let delay: TimeInterval
        if inside {
            guard state.expandTrigger == .hover, !state.isExpanded else { return }
            action = { [weak self] in self?.expand(byHover: true) }
            delay = Self.hoverOpenDelay
        } else {
            // The due-date popover is a separate window, so the pointer leaving the island isn't a close.
            guard state.isExpanded, openedByHover, state.duePickerID == nil else { return }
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
        let height = height.rounded(.up)
        guard islandHeight != height || (state.isExpanded && panel.frame.height != fittedHeight) else { return }
        islandHeight = height
        guard state.isExpanded else { return }
        fitWork?.cancel()
        guard fittedHeight != panel.frame.height else { return }
        if fittedHeight > panel.frame.height || reduceMotion || expansionBeforePreview != nil {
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
        activeScreen = screen
        var layout = IslandLayout(screen: screen)
        layout.preferredCollapsed = state.layout.preferredCollapsed
        layout.preferredExpanded = state.layout.preferredExpanded
        if state.layout != layout { state.layout = layout }
        setFrame(expanded: state.isExpanded)
    }

    private func setFrame(expanded: Bool, height: CGFloat? = nil) {
        guard let screen = activeScreen else { return }
        let layout = state.layout
        let width = (expanded ? layout.expandedWidth : layout.collapsedWidth) + 2 * IslandLayout.shoulder
        let height = height ?? (expanded ? fittedHeight : layout.barHeight)
        let size = NSSize(width: width, height: height)
        let frame = NSRect(origin: panelOrigin(for: size, on: screen), size: size)
        guard frame != panel.frame else { return }
        panel.setFrame(frame, display: false)
    }

    /// Only the transparent shoulders may extend past the display.
    private func clampedOffset(_ offset: CGFloat, width: CGFloat, on screen: NSScreen) -> CGFloat {
        let limit = max(0, (screen.frame.width - width) / 2 + IslandLayout.shoulder)
        return min(max(offset, -limit), limit)
    }

    private func panelOrigin(for size: NSSize, on screen: NSScreen) -> NSPoint {
        let offset = clampedOffset(dragOffset ?? state.islandOffset, width: size.width, on: screen)
        return NSPoint(x: screen.frame.midX - size.width / 2 + offset, y: screen.frame.maxY - size.height)
    }

    private func alignPanel() {
        guard let screen = activeScreen else { return }
        let frame = panel.frame
        let origin = panelOrigin(for: frame.size, on: screen)
        // AppKit can round half-point origins. Ignore those and our own move notifications.
        guard abs(frame.minX - origin.x) > 0.5 || abs(frame.minY - origin.y) > 0.5 else { return }
        panel.setFrameOrigin(origin)
    }

    /// Dragging the bar slides the island along the top edge (as in CodeIsland). Only the bar starts a
    /// drag, so the expanded content keeps its own drags (row reordering, text selection).
    private func handleDrag(_ event: NSEvent) {
        guard event.window === panel || dragStart != nil else { return }
        switch event.type {
        case .leftMouseDown:
            let onBar = event.locationInWindow.y >= panel.frame.height - state.layout.barHeight
            dragStart = onBar ? (NSEvent.mouseLocation.x, visibleOffset) : nil
        case .leftMouseDragged:
            guard let start = dragStart else { return }
            let delta = NSEvent.mouseLocation.x - start.mouseX
            if !state.isDraggingIsland {
                guard abs(delta) > Self.dragThreshold else { return }
                state.isDraggingIsland = true
                // A hover-open firing mid-drag would resize the panel under the pointer.
                hoverWork?.cancel()
            }
            dragOffset = start.offset + delta
            alignPanel()
        case .leftMouseUp:
            dragStart = nil
            guard let dragOffset, let screen = activeScreen else { return }
            let offset = clampedOffset(dragOffset, width: panel.frame.width, on: screen)
            self.dragOffset = nil
            state.islandOffset = abs(offset) < Self.centerSnap ? 0 : offset.rounded()
            // Snapping onto an already-saved position doesn't fire onDisplayChange.
            alignPanel()
            // The release still reaches SwiftUI as a tap on the bar; clear the flag after it's handled.
            DispatchQueue.main.async { [weak self] in self?.state.isDraggingIsland = false }
        default:
            break
        }
    }

    /// The panel's offset from the screen's center as shown, which is the stored one clamped to the screen.
    private var visibleOffset: CGFloat {
        guard let screen = activeScreen else { return state.islandOffset }
        return panel.frame.minX - (screen.frame.midX - panel.frame.width / 2)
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
        if let drag = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp], handler: {
            [weak self] event in
            MainActor.assumeIsolated { self?.handleDrag(event) }
            return event
        }) {
            monitors.append(drag)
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
