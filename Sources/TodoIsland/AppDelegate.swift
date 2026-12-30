import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let state = AppState()
    private let updater = AppUpdater()
    private var island: IslandController!
    private var settings: SettingsWindowController!
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        island = IslandController(state: state)
        settings = SettingsWindowController(state: state, updater: updater)
        state.openSettings = { [weak self] in
            self?.island.collapse()
            self?.settings.show()
        }
        island.show()
        HotKey.shared.action = { [weak self] in self?.island.toggle() }
        state.onMenuBarIconChange = { [weak self] in self?.updateStatusItem() }
        updateStatusItem()
        state.start()
    }

    // MARK: Status item

    private func updateStatusItem() {
        guard state.showMenuBarIcon else {
            if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
            statusItem = nil
            return
        }
        guard statusItem == nil else { return }
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "checklist", accessibilityDescription: "TodoIsland")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        self.statusItem = statusItem
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(NSMenuItem(
            title: state.isExpanded ? "收起" : "展开待办（\(state.shortcut.display)）",
            action: #selector(toggleIsland), keyEquivalent: ""
        ))
        menu.addItem(NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "检查更新…", action: #selector(checkForUpdates), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "刷新提醒事项", action: #selector(reloadReminders), keyEquivalent: "r"))
        menu.addItem(NSMenuItem(title: "打开“提醒事项”", action: #selector(openReminders), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出 TodoIsland", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        for item in menu.items where item.action != nil && item.action != #selector(NSApplication.terminate(_:)) {
            item.target = self
        }
    }

    @objc private func toggleIsland() { island.toggle() }

    @objc private func openSettings() { settings.show() }

    @objc private func checkForUpdates() { updater.checkForUpdates() }

    /// Opening the app again (Finder, Spotlight, `open`) shows Settings: the reliable entry
    /// point when the status item is hidden behind the notch.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings.show()
        return false
    }

    @objc private func reloadReminders() {
        Task { await state.tasks.reload() }
    }

    @objc private func openReminders() {
        Permissions.openRemindersApp()
    }
}
