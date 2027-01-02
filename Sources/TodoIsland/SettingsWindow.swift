import AppKit
import Carbon.HIToolbox
import Observation
import ServiceManagement
import SwiftUI
import TodoIslandCore

@MainActor
final class SettingsWindowController: NSObject, NSToolbarDelegate {
    private static let tabsItem = NSToolbarItem.Identifier("SettingsTabs")
    private static let refreshItem = NSToolbarItem.Identifier("RefreshTasks")

    private let state: AppState
    private let updater: AppUpdater
    private let navigation = SettingsNavigation()
    private var window: NSWindow?

    init(state: AppState, updater: AppUpdater) {
        self.state = state
        self.updater = updater
    }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(state: state, updater: updater, navigation: navigation))
            let window = EditableWindow(contentViewController: hosting)
            window.title = "TodoIsland 设置"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.titleVisibility = .hidden
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false

            let toolbar = NSToolbar(identifier: "TodoIslandSettingsToolbar")
            toolbar.delegate = self
            toolbar.displayMode = .iconOnly
            toolbar.centeredItemIdentifiers = [Self.tabsItem]
            window.toolbar = toolbar
            window.setContentSize(NSSize(width: 540, height: 544))
            window.initialFirstResponder = nil
            window.contentMinSize = NSSize(width: 460, height: 340)
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(nil)
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.tabsItem, .flexibleSpace, Self.refreshItem]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.tabsItem, .flexibleSpace, Self.refreshItem]
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: identifier)
        switch identifier {
        case Self.tabsItem:
            let tabs = SettingsTab.allCases
            let control = NSSegmentedControl(
                labels: tabs.map(\.title), trackingMode: .selectOne,
                target: self, action: #selector(selectTab(_:))
            )
            control.selectedSegment = tabs.firstIndex(of: navigation.selection) ?? 0
            control.setAccessibilityLabel("设置分类")
            for index in tabs.indices {
                control.setWidth(64, forSegment: index)
            }
            control.sizeToFit()
            item.label = "设置分类"
            item.view = control
        case Self.refreshItem:
            item.label = "刷新任务"
            item.view = NSHostingView(rootView: RefreshTasksButton(state: state))
        default:
            return nil
        }
        return item
    }

    @objc private func selectTab(_ sender: NSSegmentedControl) {
        let tabs = SettingsTab.allCases
        guard tabs.indices.contains(sender.selectedSegment) else { return }
        navigation.selection = tabs[sender.selectedSegment]
    }
}

private final class EditableWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
            performClose(nil)
            return true
        }
        return KeyEquivalents.perform(event) || super.performKeyEquivalent(with: event)
    }
}

private enum SettingsTab: CaseIterable {
    case tasks, island, system

    var title: String {
        switch self {
        case .tasks: "任务"
        case .island: "小岛"
        case .system: "系统"
        }
    }
}

@Observable
private final class SettingsNavigation {
    var selection: SettingsTab = .tasks
}

private struct SettingsView: View {
    let state: AppState
    let updater: AppUpdater
    let navigation: SettingsNavigation
    @State private var sectionsText = ""
    @State private var loginError: String?

    var body: some View {
        Group {
            switch navigation.selection {
            case .tasks: TaskSettings(state: state, sectionsText: $sectionsText)
            case .island: IslandSettings(state: state)
            case .system: SystemSettings(state: state, updater: updater, loginError: $loginError)
            }
        }
        .formStyle(.grouped)
        .scrollIndicators(.hidden)
        .onAppear { sectionsText = state.tasks.sectionTags.joined(separator: ", ") }
    }
}

private struct RefreshTasksButton: View {
    let state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isRefreshing = false

    var body: some View {
        Button {
            guard !isRefreshing else { return }
            isRefreshing = true
            Task {
                await state.tasks.reload()
                isRefreshing = false
            }
        } label: {
            Group {
                if isRefreshing && !reduceMotion {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: isRefreshing ? "hourglass" : "arrow.clockwise")
                }
            }
            .frame(width: 16, height: 16)
        }
        .glassAction()
        .buttonBorderShape(.circle)
        .disabled(isRefreshing)
        .help(isRefreshing ? "正在刷新任务" : "刷新任务")
        .accessibilityLabel(isRefreshing ? "正在刷新任务" : "刷新任务")
    }
}

// MARK: - 任务

private struct TaskSettings: View {
    @Bindable var state: AppState
    @Binding var sectionsText: String

    var body: some View {
        Form {
            Section {
                Picker("任务来源", selection: $state.taskSource) {
                    ForEach(BackendKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                if state.taskSource == .googleTasks {
                    googleAccount
                }
            }

            Section("范围与列表") {
                Picker("显示范围", selection: scopeBinding) {
                    ForEach(TaskScope.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                if state.tasks.lists.isEmpty {
                    emptyListsRow
                } else {
                    ForEach(state.tasks.lists) { list in
                        Toggle(isOn: listBinding(list.id)) {
                            HStack(spacing: 8) {
                                Circle().fill(list.color).frame(width: 8, height: 8)
                                    .accessibilityHidden(true)
                                Text(list.title)
                            }
                        }
                        .toggleStyle(.switch)
                    }
                }
            }

            Section("标签分区") {
                TextField("分区顺序", text: $sectionsText, prompt: Text("ongoing, todo"))
                    .help("用逗号分隔标签。跨分区拖动会改写备注首行的 #标签。")
                    .onSubmit(applySections)
                    .onChange(of: sectionsText) { _, text in
                        if !text.trimmingCharacters(in: .whitespaces).hasSuffix(",") { applySections() }
                    }

                if let last = state.tasks.sectionTags.last {
                    LabeledContent("未匹配的任务归入", value: "#\(last)")
                } else {
                    Text("不分区").foregroundStyle(.secondary)
                }

                if state.tasks.notice == .remindersTagsNeedFullDiskAccess {
                    LabeledContent {
                        Button("打开设置…", action: Permissions.requestFullDiskAccess)
                            .glassAction()
                            .accessibilityLabel("打开完全磁盘访问权限设置")
                    } label: {
                        SettingsNotice("读取原生标签需完全磁盘访问权限")
                            .help("备注里的 #标签无需此权限。")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var googleAccount: some View {
        LabeledContent {
            HStack(spacing: 10) {
                Text(state.google.isConnected ? "已连接" : "未连接")
                    .foregroundStyle(.secondary)
                if state.google.isConnected {
                    Button("断开连接", action: state.disconnectGoogle)
                        .glassAction()
                } else {
                    Button(state.google.needsKeychainAccess ? "允许访问钥匙串…" : (state.google.isConnecting ? "等待授权…" : "连接…")) {
                        Task { await state.connectGoogle() }
                    }
                    .glassAction(prominent: true)
                    .disabled(state.google.isConnecting)
                }
            }
        } label: {
            Text("Google 账号")
        }

        if !state.google.hasBuiltInCredentials {
            TextField("客户端 ID", text: googleClientIDBinding, prompt: Text("…apps.googleusercontent.com"))
            SecureField("客户端密钥", text: googleClientSecretBinding, prompt: Text("GOCSPX-…"))
        }

        if let error = state.google.error {
            SettingsNotice(error, isError: true)
        }
    }

    @ViewBuilder
    private var emptyListsRow: some View {
        if state.tasks.access == .granted {
            Text("暂无任务列表").foregroundStyle(.secondary)
        } else if state.tasks.kind == .reminders {
            LabeledContent {
                Button("打开设置…") { Permissions.open(.reminders) }
                    .glassAction()
                    .accessibilityLabel("打开提醒事项权限设置")
            } label: {
                SettingsNotice("未获得提醒事项访问权限")
            }
        } else {
            Text("连接 Google 账号后可选任务列表").foregroundStyle(.secondary)
        }
    }

    private var googleClientIDBinding: Binding<String> {
        Binding { state.google.clientID } set: { state.google.clientID = $0 }
    }

    private var googleClientSecretBinding: Binding<String> {
        Binding { state.google.clientSecret } set: { state.google.clientSecret = $0 }
    }

    private var scopeBinding: Binding<TaskScope> {
        Binding { state.tasks.scope } set: { state.tasks.scope = $0 }
    }

    private func applySections() {
        state.tasks.sectionTags = TagSections.parse(sectionsText)
    }

    private func listBinding(_ id: String) -> Binding<Bool> {
        Binding {
            !state.tasks.excludedListIDs.contains(id)
        } set: { shown in
            if shown {
                state.tasks.excludedListIDs.remove(id)
            } else {
                state.tasks.excludedListIDs.insert(id)
            }
        }
    }
}

// MARK: - 小岛

private struct IslandSettings: View {
    @Bindable var state: AppState
    @State private var displays: [Displays.Display] = []

    var body: some View {
        Form {
            Section("尺寸") {
                IslandWidthSlider(state: state, expanded: false)
                IslandWidthSlider(state: state, expanded: true)
                HStack {
                    Spacer()
                    Button("恢复默认宽度", action: state.resetIslandWidths)
                        .glassAction()
                }
            }

            Section("交互与位置") {
                Picker("展开方式", selection: $state.expandTrigger) {
                    ForEach(ExpandTrigger.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                LabeledContent("展开快捷键") {
                    ShortcutRecorderField(state: state)
                }

                Picker("所在显示器", selection: $state.displayID) {
                    Text("主屏幕").tag(nil as String?)
                    ForEach(displays) { display in
                        Text(display.name).tag(Optional(display.id))
                    }
                    if let id = state.displayID, !displays.contains(where: { $0.id == id }) {
                        Text("显示器已断开（暂用主屏幕）").tag(Optional(id))
                    }
                }
                .pickerStyle(.menu)

                LabeledContent("水平位置") {
                    HStack(spacing: 10) {
                        if state.islandOffset != 0 {
                            Text("\(Int(state.islandOffset)) pt")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Button("居中") { state.islandOffset = 0 }
                            .glassAction()
                            .disabled(state.islandOffset == 0)
                    }
                }
                .help("拖动小岛顶栏可调整水平位置。")
            }

            Section {
                Picker("识别方式", selection: $state.mode) {
                    ForEach(ActivityMonitor.Mode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                if state.mode == .ocr {
                    Picker("OCR 采样间隔", selection: $state.ocrInterval) {
                        ForEach(AppState.ocrIntervals, id: \.self) { Text("\(Int($0)) 秒").tag($0) }
                    }
                    .pickerStyle(.menu)
                }

                if !state.accessibilityTrusted {
                    LabeledContent {
                        Button("打开设置…") { Permissions.open(.accessibility) }
                            .glassAction()
                            .accessibilityLabel("打开辅助功能权限设置")
                    } label: {
                        SettingsNotice("读取窗口标题需辅助功能权限")
                    }
                }

                if state.mode == .ocr && !state.screenCaptureGranted {
                    LabeledContent {
                        Button("打开设置…") { Permissions.open(.screenCapture) }
                            .glassAction()
                            .accessibilityLabel("打开屏幕录制权限设置")
                    } label: {
                        SettingsNotice("识别屏幕文字需屏幕录制权限")
                    }
                }
            } header: {
                Text("当前活动识别")
            } footer: {
                if state.mode == .ocr { Text("OCR 文字仅保存在内存中。") }
            }
        }
        .onAppear { displays = Displays.all }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displays = Displays.all
        }
    }
}

private struct IslandWidthSlider: View {
    let state: AppState
    let expanded: Bool

    var body: some View {
        let layout = state.layout
        let title = expanded ? "展开宽度" : "收起宽度"
        let range = expanded ? layout.expandedRange : layout.collapsedRange
        let width = expanded ? layout.expandedWidth : layout.collapsedWidth
        let readout = "\(Double(width).formatted(.number.precision(.fractionLength(0)))) pt"
        LabeledContent(title) {
            HStack(spacing: 12) {
                Slider(value: widthBinding, in: range) {
                    Text(title)
                } onEditingChanged: { editing in
                    state.previewIslandWidth(expanded: expanded, editing: editing)
                }
                .labelsHidden()
                .disabled(range.lowerBound == range.upperBound)
                .onDisappear { state.previewIslandWidth(expanded: expanded, editing: false) }
                .accessibilityValue(Text(readout))
                .frame(minWidth: 100, maxWidth: 200)

                Text(readout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 54, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
    }

    private var widthBinding: Binding<CGFloat> {
        Binding {
            expanded ? state.layout.expandedWidth : state.layout.collapsedWidth
        } set: { width in
            state.setIslandWidth(width, expanded: expanded)
        }
    }
}

// MARK: - 系统

private struct SystemSettings: View {
    @Bindable var state: AppState
    @Bindable var updater: AppUpdater
    @Binding var loginError: String?
    @State private var loginStatus: SMAppService.Status = .notRegistered

    var body: some View {
        Form {
            Section("启动") {
                Toggle("登录时启动", isOn: launchAtLogin)
                    .toggleStyle(.switch)

                if loginStatus == .requiresApproval {
                    LabeledContent {
                        Button("打开登录项…") { SMAppService.openSystemSettingsLoginItems() }
                            .glassAction()
                    } label: {
                        SettingsNotice("需在登录项中允许后台运行")
                    }
                }

                if let loginError { SettingsNotice(loginError, isError: true) }
            }

            Section("更新") {
                Toggle("自动检查更新", isOn: $updater.automaticallyChecks)
                    .toggleStyle(.switch)
                LabeledContent {
                    Button("检查更新…", action: updater.checkForUpdates)
                        .glassAction()
                        .disabled(!updater.canCheck)
                } label: {
                    Text("当前版本 \(AppUpdater.currentVersion)")
                }
            }

            Section("应用") {
                Toggle("显示菜单栏图标", isOn: $state.showMenuBarIcon)
                    .toggleStyle(.switch)
                HStack {
                    Spacer()
                    Button("退出 TodoIsland") { NSApp.terminate(nil) }
                        .glassAction()
                        .help("退出 TodoIsland（⌘Q）")
                }
            }
        }
        .onAppear(perform: refreshLoginStatus)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshLoginStatus()
        }
    }

    private func refreshLoginStatus() {
        loginStatus = SMAppService.mainApp.status
    }

    private var launchAtLogin: Binding<Bool> {
        Binding {
            loginStatus == .enabled || loginStatus == .requiresApproval
        } set: { enabled in
            let service = SMAppService.mainApp
            do {
                if enabled { try service.register() } else { try service.unregister() }
                loginError = nil
            } catch {
                loginError = error.localizedDescription
            }
            loginStatus = service.status
        }
    }
}

private struct SettingsNotice: View {
    let text: String
    let isError: Bool

    init(_ text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }

    var body: some View {
        Label(text, systemImage: isError ? "exclamationmark.circle" : "exclamationmark.triangle")
            .foregroundStyle(isError ? Color.red : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    @ViewBuilder
    func glassAction(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                buttonStyle(.glassProminent).buttonBorderShape(.capsule)
            } else {
                buttonStyle(.glass).buttonBorderShape(.capsule)
            }
        } else if prominent {
            buttonStyle(.borderedProminent)
        } else {
            buttonStyle(.bordered)
        }
    }
}

// MARK: - Shortcut Recorder

private struct ShortcutRecorderField: View {
    let state: AppState
    @State private var recordingWindow: NSWindow?
    @State private var monitor: Any?

    private var recording: Bool { monitor != nil }

    var body: some View {
        HStack(spacing: 8) {
            if !state.shortcutRegistered && !recording {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .help("该快捷键被其他应用占用")
                    .accessibilityLabel("该快捷键被其他应用占用")
            }
            if state.shortcut != .default && !recording {
                Button {
                    state.shortcut = .default
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .glassAction()
                .buttonBorderShape(.circle)
                .help("恢复默认快捷键（F9）")
                .accessibilityLabel("恢复默认快捷键")
            }
            Button(recording ? "按下快捷键…" : state.shortcut.display) {
                recording ? stop() : start()
            }
            .monospacedDigit()
            .glassAction()
            .help("按功能键，或用 Control、Option、Command 组合。Esc 取消录制。")
            .accessibilityLabel(recording ? "按下快捷键" : "录制展开快捷键")
            .accessibilityValue(recording ? "正在录制" : state.shortcut.display)
        }
        .onDisappear(perform: stop)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { notification in
            if let window = notification.object as? NSWindow, window === recordingWindow { stop() }
        }
    }

    private func start() {
        recordingWindow = NSApp.keyWindow
        state.pauseShortcut()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stop()
            } else if let shortcut = Shortcut(event: event) {
                removeMonitor()
                state.shortcut = shortcut
            }
            return nil
        }
        if monitor == nil { state.registerShortcut() }
    }

    private func stop() {
        guard recording else { return }
        removeMonitor()
        state.registerShortcut()
    }

    private func removeMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recordingWindow = nil
    }
}
