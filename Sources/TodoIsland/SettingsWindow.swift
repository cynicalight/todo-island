import TodoIslandCore
import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

@MainActor
final class SettingsWindowController {
    private let state: AppState
    private let updater: AppUpdater
    private var window: NSWindow?

    init(state: AppState, updater: AppUpdater) {
        self.state = state
        self.updater = updater
    }

    func show() {
        if window == nil {
            let view = SettingsView(state: state, updater: updater)
            let window = EditableWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "TodoIsland 设置"
            window.styleMask = [.titled, .closable, .resizable]
            window.setContentSize(NSSize(width: 480, height: 640))
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

private final class EditableWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        KeyEquivalents.perform(event) || super.performKeyEquivalent(with: event)
    }
}

private struct SettingsView: View {
    @Bindable var state: AppState
    @Bindable var updater: AppUpdater
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var sectionsText = ""

    var body: some View {
        Form {
            Section("通用") {
                Picker("展开方式", selection: $state.expandTrigger) {
                    ForEach(ExpandTrigger.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("展开快捷键") {
                    ShortcutRecorderField(state: state)
                }
                Toggle("开机自动启动", isOn: launchAtLogin)
                if loginStatus == .requiresApproval {
                    Button("需要在“登录项”中允许 TodoIsland") { SMAppService.openSystemSettingsLoginItems() }
                        .buttonStyle(.link)
                }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }

            Section("显示") {
                Picker("显示器", selection: $state.displayID) {
                    Text("主屏幕（带菜单栏）").tag(String?.none)
                    ForEach(Displays.all) { display in
                        Text(display.name).tag(Optional(display.id))
                    }
                    if let id = state.displayID, !Displays.all.contains(where: { $0.id == id }) {
                        Text("未连接的显示器（暂用主屏幕）").tag(Optional(id))
                    }
                }
            }

            Section("识别当前活动") {
                Picker("方式", selection: $state.mode) {
                    ForEach(ActivityMonitor.Mode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("OCR 间隔", selection: $state.ocrInterval) {
                    ForEach(AppState.ocrIntervals, id: \.self) { Text("\(Int($0)) 秒").tag($0) }
                }
                .disabled(state.mode != .ocr)
            }

            Section {
                Picker("来源", selection: $state.taskSource) {
                    ForEach(BackendKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                if state.taskSource == .googleTasks {
                    LabeledContent("Google 账号") {
                        if state.google.isConnected {
                            Button("断开连接") { state.disconnectGoogle() }
                        } else {
                            Button(state.google.isConnecting ? "等待授权…" : "连接…") {
                                Task { await state.connectGoogle() }
                            }
                            .disabled(state.google.isConnecting)
                        }
                    }
                    TextField("OAuth 客户端 ID", text: googleClientIDBinding)
                        .textFieldStyle(.roundedBorder)
                    SecureField("OAuth 客户端密钥", text: googleClientSecretBinding)
                        .textFieldStyle(.roundedBorder)
                    if let error = state.google.error {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
            } header: {
                Text("任务来源")
            } footer: {
                if state.taskSource == .googleTasks {
                    Text("在 Google Cloud 控制台建一个“桌面应用”OAuth 客户端并启用 Tasks API，把客户端 ID 和密钥填在这里。授权会在浏览器里完成，刷新令牌只存在钥匙串。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("读取“提醒事项”里未完成的条目。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Picker("范围", selection: scopeBinding) {
                    ForEach(TaskScope.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                if state.tasks.lists.isEmpty {
                    Text(state.tasks.access == .granted
                        ? "没有可显示的列表"
                        : (state.tasks.kind == .reminders ? "未获得“提醒事项”访问权限" : "未连接 Google Tasks"))
                        .foregroundStyle(.secondary)
                }
                ForEach(state.tasks.lists) { list in
                    Toggle(isOn: listBinding(list.id)) {
                        Label {
                            Text(list.title)
                        } icon: {
                            Circle().fill(list.color).frame(width: 10, height: 10)
                        }
                    }
                }
            } header: {
                Text("显示的任务")
            } footer: {
                Text("“今天”包含今天到期和已过期的任务，“已计划”包含所有设了日期的任务。范围和下面的列表开关同时生效；新建的列表默认显示。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                if state.tasks.canSyncOrder {
                    Toggle("拖动顺序写入提醒事项优先级", isOn: syncBinding)
                } else {
                    Text("这个来源没有顺序字段，拖动只改本机顺序。")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("顺序")
            } footer: {
                if state.tasks.canSyncOrder {
                    Text("提醒事项没有对外的顺序字段，所以拖动的名次写进 priority（1…9，第 9 条之后共用 9）。要让两边显示一致，把“提醒事项”里这些列表的排序切成“优先级”；打开后岛内顺序以优先级为准，条目原有的优先标记会被覆盖。关闭后拖动只改本机顺序。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                TextField("分区标签", text: $sectionsText, prompt: Text("ongoing, todo"))
                    .onSubmit(applySections)
                    .onChange(of: sectionsText) { _, text in
                        // Apply once the text forms a complete list, so a trailing comma doesn't flicker sections.
                        if !text.trimmingCharacters(in: .whitespaces).hasSuffix(",") { applySections() }
                    }
                // Notes-line #tags work without it; only Reminders' real tags need Full Disk Access.
                if state.tasks.notice == .remindersTagsNeedFullDiskAccess {
                    LabeledContent("“提醒事项”里的真正标签") {
                        Button("授予完全磁盘访问权限…", action: Permissions.requestFullDiskAccess)
                    }
                    Text("备注第一行的 #标签 不需要这个权限。想让“提醒事项”里打的真正标签也参与分区，就把 TodoIsland 拖进“完全磁盘访问权限”列表并打开，再重启 TodoIsland。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("分区")
            } footer: {
                Text("按标签分区，逗号分隔，按顺序显示，空分区也会显示。标签来自备注里写的 #标签；提醒事项还会带上它的真正标签。带多个标签的条目归入最靠前的分区，没有匹配标签的归入最后一个分区；留空则不分区。把条目拖进别的分区时，岛把它备注的第一行改成 #标签，所以在原 app 里它是备注文字，不会出现在标签筛选里。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            CardDivider()

            SettingsRow("水平位置") {
                HStack(spacing: 8) {
                    Text(state.islandOffset == 0 ? "居中（拖动小岛顶栏可左右移动）" : "已偏移 \(Int(state.islandOffset)) pt")
                        .foregroundStyle(.secondary)
                    Button("居中") { state.islandOffset = 0 }
                        .disabled(state.islandOffset == 0)
                }
            }

            Section {
                Toggle("自动检查更新", isOn: $updater.automaticallyChecks)
                Button("检查更新…", action: updater.checkForUpdates)
                    .disabled(!updater.canCheck)
            } header: {
                Text("更新")
            } footer: {
                Text("当前版本 \(AppUpdater.currentVersion)。每天检查一次 GitHub Releases，有新版本时提示下载安装。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // The status item can be hidden behind the notch, leaving no other way to quit.
            Section {
                Button("退出 TodoIsland", role: .destructive) { NSApp.terminate(nil) }
            } footer: {
                Text("也可以在小岛或这个窗口里按 ⌘Q。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 420, minHeight: 420)
        .onAppear {
            loginStatus = SMAppService.mainApp.status
            sectionsText = state.tasks.sectionTags.joined(separator: ", ")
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

    private var syncBinding: Binding<Bool> {
        Binding { state.tasks.syncsOrderToPriority } set: { state.tasks.syncsOrderToPriority = $0 }
    }

    private func applySections() {
        state.tasks.sectionTags = TagSections.parse(sectionsText)
    }

    private var launchAtLogin: Binding<Bool> {
        Binding {
            loginStatus == .enabled || loginStatus == .requiresApproval
        } set: { on in
            do {
                if on {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                loginError = nil
            } catch {
                loginError = error.localizedDescription
            }
            loginStatus = SMAppService.mainApp.status
        }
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

/// Click, then press a function key or a combination containing ⌃, ⌥ or ⌘. Esc cancels.
private struct ShortcutRecorderField: View {
    let state: AppState
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 8) {
            if !state.shortcutRegistered {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .help("该快捷键被其他应用占用")
            }
            Button(recording ? "按下新组合…" : state.shortcut.display) {
                recording ? stop() : start()
            }
            .monospaced()
            if state.shortcut != .default && !recording {
                Button("恢复默认") { state.shortcut = .default }
                    .buttonStyle(.link)
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        state.pauseShortcut()
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stop()
            } else if let shortcut = Shortcut(event: event) {
                recording = false
                removeMonitor()
                state.shortcut = shortcut  // didSet re-registers
            }
            return nil
        }
    }

    private func stop() {
        guard recording else { return }
        recording = false
        removeMonitor()
        state.registerShortcut()
    }

    private func removeMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
