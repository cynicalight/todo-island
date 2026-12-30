import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI
import TodoIslandCore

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
            let hosting = NSHostingController(rootView: view)
            let window = EditableWindow(contentViewController: hosting)
            let toolbar = NSToolbar(identifier: "TodoIslandSettingsToolbar")
            toolbar.showsBaselineSeparator = false
            window.title = "TodoIsland 设置"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.toolbar = toolbar
            window.toolbarStyle = .unified
            window.isMovableByWindowBackground = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.initialFirstResponder = nil
            window.setContentSize(NSSize(width: 500, height: 540))
            window.minSize = NSSize(width: 460, height: 420)
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(nil)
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

// MARK: - Navigation Tabs

private enum SettingsTab: String, CaseIterable, Identifiable {
    case tasks
    case island
    case system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tasks: "任务"
        case .island: "小岛"
        case .system: "系统"
        }
    }

    var symbol: String {
        switch self {
        case .tasks: "checklist"
        case .island: "menubar.dock.rectangle"
        case .system: "gearshape"
        }
    }
}

// MARK: - Root Settings View

private struct SettingsView: View {
    @Bindable var state: AppState
    @Bindable var updater: AppUpdater

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @Namespace private var tabNamespace
    @State private var selectedTab: SettingsTab = .tasks
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var sectionsText = ""
    @State private var isRefreshing = false

    var body: some View {
        ZStack {
            SettingsBackdrop(reduceTransparency: reduceTransparency)
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch selectedTab {
                    case .tasks:
                        tasksTabContent
                    case .island:
                        islandTabContent
                    case .system:
                        systemTabContent
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .softTopScrollEdge()
            .safeAreaInset(edge: .top, spacing: 0) {
                topNavigationBar
            }
            .ignoresSafeArea(.container, edges: .top)
        }
        .frame(minWidth: 460, minHeight: 420)
        .onAppear {
            loginStatus = SMAppService.mainApp.status
            sectionsText = state.tasks.sectionTags.joined(separator: ", ")
        }
    }

    // MARK: Floating Liquid Glass Header

    private var topNavigationBar: some View {
        HStack(spacing: 12) {
            // Reserve space for the native macOS traffic lights on the leading edge.
            Color.clear
                .frame(width: 72, height: 32)

            Spacer(minLength: 0)

            liquidGlassTabSwitcher

            Spacer(minLength: 0)

            HStack {
                Spacer(minLength: 0)
                refreshButton
            }
            .frame(width: 72, height: 32)
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }

    @ViewBuilder
    private var liquidGlassTabSwitcher: some View {
        let pills = HStack(spacing: 2) {
            ForEach(SettingsTab.allCases) { tab in
                TabSegmentButton(
                    tab: tab,
                    isSelected: selectedTab == tab,
                    namespace: tabNamespace,
                    isDark: colorScheme == .dark
                ) {
                    if reduceMotion {
                        selectedTab = tab
                    } else {
                        withAnimation(.snappy(duration: 0.22, extraBounce: 0.03)) {
                            selectedTab = tab
                        }
                    }
                }
            }
        }
        .padding(4)

        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 8) {
                pills.glassEffect(.regular.interactive(), in: .capsule)
            }
        } else {
            pills
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(0.10), lineWidth: 0.75))
        }
    }

    @ViewBuilder
    private var refreshButton: some View {
        let button = Button {
            guard !isRefreshing else { return }
            isRefreshing = true
            Task {
                await state.tasks.reload()
                try? await Task.sleep(for: .milliseconds(350))
                isRefreshing = false
            }
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 12, weight: .medium))
                .rotationEffect(.degrees(isRefreshing ? 360 : 0))
                .animation(
                    reduceMotion || !isRefreshing ? nil : .linear(duration: 0.6).repeatForever(autoreverses: false),
                    value: isRefreshing
                )
                .frame(width: 16, height: 16)
        }
        .help("刷新任务")
        .accessibilityLabel("刷新任务")

        if #available(macOS 26.0, *) {
            GlassEffectContainer {
                button
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
            }
        } else {
            button
                .buttonStyle(.bordered)
                .clipShape(Circle())
        }
    }

    // MARK: Tab 1 — Tasks

    @ViewBuilder
    private var tasksTabContent: some View {
        SettingsCard(title: "任务来源") {
            SettingsRow("来源") {
                Picker("", selection: $state.taskSource) {
                    ForEach(BackendKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 210)
            }

            if state.taskSource == .googleTasks {
                CardDivider()
                SettingsRow {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(state.google.isConnected ? Color.green : Color.secondary.opacity(0.45))
                            .frame(width: 7, height: 7)
                        Text("Google 账号")
                        Text(state.google.isConnected ? "已连接" : "未连接")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                } control: {
                    if state.google.isConnected {
                        Button("断开连接") { state.disconnectGoogle() }
                            .glassSecondaryButtonStyle()
                    } else {
                        Button(state.google.isConnecting ? "等待授权…" : "连接…") {
                            Task { await state.connectGoogle() }
                        }
                        .disabled(state.google.isConnecting)
                        .glassPrimaryButtonStyle()
                    }
                }

                if !state.google.hasBuiltInCredentials {
                    CardDivider()
                    SettingsRow("客户端 ID") {
                        TextField("…apps.googleusercontent.com", text: googleClientIDBinding)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .concentricInputField(isDark: colorScheme == .dark)
                            .frame(width: 240)
                    }
                    CardDivider()
                    SettingsRow("客户端密钥") {
                        SecureField("GOCSPX-…", text: googleClientSecretBinding)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .concentricInputField(isDark: colorScheme == .dark)
                            .frame(width: 240)
                    }
                }

                if let error = state.google.error {
                    CardDivider()
                    InlineStatusBanner(text: error, isError: true)
                }
            }
        }

        SettingsCard(
            title: "范围与列表",
            badge: state.tasks.lists.isEmpty ? nil : "\(visibleListCount)/\(state.tasks.lists.count)"
        ) {
            SettingsRow("显示范围") {
                Picker("", selection: scopeBinding) {
                    ForEach(TaskScope.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 210)
            }

            CardDivider()

            if state.tasks.lists.isEmpty {
                emptyListsRow
            } else {
                ForEach(Array(state.tasks.lists.enumerated()), id: \.element.id) { index, list in
                    if index > 0 { CardDivider() }
                    SettingsRow {
                        HStack(spacing: 9) {
                            Circle()
                                .fill(list.color)
                                .frame(width: 9, height: 9)
                            Text(list.title)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    } control: {
                        Toggle("", isOn: listBinding(list.id))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .tint(.orange)
                    }
                }
            }
        }

        SettingsCard(
            title: "标签分区",
            footnote: "跨分区拖动自动改写备注首行 #标签；岛内拖动顺序独立保存在本机。"
        ) {
            SettingsRow("分区顺序") {
                HStack(spacing: 6) {
                    Image(systemName: "number")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    TextField("ongoing, todo", text: $sectionsText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .onSubmit(applySections)
                        .onChange(of: sectionsText) { _, text in
                            if !text.trimmingCharacters(in: .whitespaces).hasSuffix(",") { applySections() }
                        }
                }
                .concentricInputField(isDark: colorScheme == .dark)
                .frame(width: 220)
            }

            CardDivider()
            sectionTagsPreviewRow

            if state.tasks.notice == .remindersTagsNeedFullDiskAccess {
                CardDivider()
                SettingsRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("原生提醒事项标签")
                        Text("备注 #标签 无需授权；读取原生标签需完全磁盘访问权限")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                } control: {
                    Button("去授权…", action: Permissions.requestFullDiskAccess)
                        .glassSecondaryButtonStyle()
                }
            }
        }
    }

    @ViewBuilder
    private var emptyListsRow: some View {
        if state.tasks.access == .granted {
            HStack {
                Text("暂无任务列表")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
        } else if state.tasks.kind == .reminders {
            SettingsRow {
                Label("未获得“提醒事项”访问权限", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
            } control: {
                Button("系统设置…") { Permissions.open(.reminders) }
                    .glassSecondaryButtonStyle()
            }
        } else {
            HStack {
                Text("连接 Google 账号后将在此列出任务列表")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
        }
    }

    private var sectionTagsPreviewRow: some View {
        HStack(spacing: 6) {
            if state.tasks.sectionTags.isEmpty {
                Text("单列表平铺，不分区")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(Array(state.tasks.sectionTags.enumerated()), id: \.offset) { index, tag in
                            let isCatchAll = index == state.tasks.sectionTags.count - 1
                            HStack(spacing: 4) {
                                Text("#\(tag)")
                                    .font(.system(size: 11, weight: .medium))
                                if isCatchAll {
                                    Text("默认归入")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.primary.opacity(colorScheme == .dark ? 0.09 : 0.06), in: Capsule())
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: Tab 2 — Island & Activity

    @ViewBuilder
    private var islandTabContent: some View {
        SettingsCard(title: "交互与显示") {
            SettingsRow("展开方式") {
                Picker("", selection: $state.expandTrigger) {
                    ForEach(ExpandTrigger.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 190)
            }

            CardDivider()

            SettingsRow("展开快捷键") {
                ShortcutRecorderField(state: state)
            }

            CardDivider()

            SettingsRow("所在显示器") {
                Picker("", selection: $state.displayID) {
                    Text("主屏幕（带菜单栏）").tag(String?.none)
                    ForEach(Displays.all) { display in
                        Text(display.name).tag(Optional(display.id))
                    }
                    if let id = state.displayID, !Displays.all.contains(where: { $0.id == id }) {
                        Text("未连接的显示器（暂用主屏幕）").tag(Optional(id))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: 220, alignment: .trailing)
            }

            CardDivider()

            SettingsRow("水平位置") {
                HStack(spacing: 8) {
                    Text(state.islandOffset == 0 ? "居中（拖动小岛顶栏可左右移动）" : "已偏移 \(Int(state.islandOffset)) pt")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Button("居中") { state.islandOffset = 0 }
                        .disabled(state.islandOffset == 0)
                        .glassSecondaryButtonStyle()
                }
            }
        }

        SettingsCard(
            title: "当前活动识别",
            footnote: "识别结果与任务标题做本地关键词匹配；OCR 文字仅留内存，不落盘。"
        ) {
            SettingsRow("识别方式") {
                Picker("", selection: $state.mode) {
                    ForEach(ActivityMonitor.Mode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }

            if state.mode == .ocr {
                CardDivider()
                SettingsRow("OCR 采样间隔") {
                    Picker("", selection: $state.ocrInterval) {
                        ForEach(AppState.ocrIntervals, id: \.self) { Text("\(Int($0)) 秒").tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
            }

            if !state.accessibilityTrusted {
                CardDivider()
                SettingsRow {
                    Label("读取窗口标题需辅助功能权限", systemImage: "hand.raised.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                } control: {
                    Button("去授权…") { Permissions.open(.accessibility) }
                        .glassSecondaryButtonStyle()
                }
            }

            if state.mode == .ocr && !state.screenCaptureGranted {
                CardDivider()
                SettingsRow {
                    Label("屏幕文字识别需屏幕录制权限", systemImage: "rectangle.dashed.badge.record")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                } control: {
                    Button("去授权…") { Permissions.open(.screenCapture) }
                        .glassSecondaryButtonStyle()
                }
            }
        }
    }

    // MARK: Tab 3 — System

    @ViewBuilder
    private var systemTabContent: some View {
        SettingsCard(title: "启动与更新") {
            SettingsRow("开机自动启动") {
                Toggle("", isOn: launchAtLogin)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(.orange)
            }

            if loginStatus == .requiresApproval {
                CardDivider()
                SettingsRow {
                    Text("需在系统“登录项”中允许后台运行")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                } control: {
                    Button("打开登录项…") { SMAppService.openSystemSettingsLoginItems() }
                        .glassSecondaryButtonStyle()
                }
            }

            if let loginError {
                CardDivider()
                InlineStatusBanner(text: loginError, isError: true)
            }

            CardDivider()

            SettingsRow("自动检查更新") {
                Toggle("", isOn: $updater.automaticallyChecks)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(.orange)
            }

            CardDivider()

            SettingsRow {
                HStack(spacing: 8) {
                    Text("当前版本")
                    Text("v\(AppUpdater.currentVersion)")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            } control: {
                Button("检查更新…", action: updater.checkForUpdates)
                    .disabled(!updater.canCheck)
                    .glassSecondaryButtonStyle()
            }
        }

        SettingsCard(title: "应用") {
            SettingsRow("显示菜单栏图标") {
                Toggle("显示菜单栏图标", isOn: $state.showMenuBarIcon)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(.orange)
            }

            CardDivider()

            SettingsRow {
                HStack(spacing: 8) {
                    Text("退出 TodoIsland")
                    Text("⌘Q")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            } control: {
                Button {
                    NSApp.terminate(nil)
                } label: {
                    Text("退出")
                        .foregroundStyle(.red)
                }
                .glassSecondaryButtonStyle()
            }
        }
    }

    // MARK: Bindings & Helpers

    private var visibleListCount: Int {
        state.tasks.lists.filter { !state.tasks.excludedListIDs.contains($0.id) }.count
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

// MARK: - Liquid Glass & Translucent Surfaces

/// Behind-window desktop vibrancy paired with a subtle ambient light field so Liquid Glass
/// controls in the floating header refract gentle depth in both Light and Dark appearances.
private struct SettingsBackdrop: View {
    let reduceTransparency: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            if reduceTransparency {
                Color(nsColor: .windowBackgroundColor)
            } else {
                BehindWindowVibrancy()
                Color(nsColor: .windowBackgroundColor)
                    .opacity(colorScheme == .dark ? 0.36 : 0.44)
                GeometryReader { proxy in
                    Circle()
                        .fill(Color.orange.opacity(colorScheme == .dark ? 0.14 : 0.10))
                        .frame(width: proxy.size.width * 0.65, height: proxy.size.width * 0.65)
                        .blur(radius: 70)
                        .offset(x: -proxy.size.width * 0.12, y: -proxy.size.height * 0.22)
                    Circle()
                        .fill(Color.cyan.opacity(colorScheme == .dark ? 0.08 : 0.06))
                        .frame(width: proxy.size.width * 0.55, height: proxy.size.width * 0.55)
                        .blur(radius: 75)
                        .offset(x: proxy.size.width * 0.45, y: proxy.size.height * 0.45)
                }
                .allowsHitTesting(false)
            }
        }
    }
}

private struct BehindWindowVibrancy: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

private struct TabSegmentButton: View {
    let tab: SettingsTab
    let isSelected: Bool
    let namespace: Namespace.ID
    let isDark: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                Text(tab.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
            }
            .foregroundStyle(isSelected ? .primary : .secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background {
                if isSelected {
                    Capsule()
                        .fill(.primary.opacity(isDark ? 0.15 : 0.10))
                        .overlay(
                            Capsule()
                                .strokeBorder(.white.opacity(isDark ? 0.20 : 0.65), lineWidth: 0.75)
                        )
                        .matchedGeometryEffect(id: "selectedSettingsTab", in: namespace)
                } else if isHovered {
                    Capsule()
                        .fill(.primary.opacity(0.05))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// Content-layer card: standard translucent material (keeping Liquid Glass exclusively in the
/// floating control layer per HIG) with concentric 16pt corners and a specular top hairline.
private struct SettingsCard<Content: View>: View {
    let title: String
    var badge: String? = nil
    var footnote: String? = nil
    @ViewBuilder let content: Content

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private static var radius: CGFloat { 16 }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let badge {
                    Text(badge)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .background {
                let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                if reduceTransparency {
                    shape.fill(Color(nsColor: .controlBackgroundColor))
                } else {
                    shape.fill(.thinMaterial)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                .white.opacity(colorScheme == .dark ? 0.18 : 0.65),
                                .primary.opacity(colorScheme == .dark ? 0.08 : 0.07),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
            }
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.18 : 0.04), radius: 10, x: 0, y: 4)

            if let footnote {
                Text(footnote)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.top, 1)
            }
        }
    }
}

private struct SettingsRow<LabelContent: View, Control: View>: View {
    @ViewBuilder let label: LabelContent
    @ViewBuilder let control: Control

    init(_ title: String, @ViewBuilder control: () -> Control) where LabelContent == Text {
        self.label = Text(title)
        self.control = control()
    }

    init(@ViewBuilder label: () -> LabelContent, @ViewBuilder control: () -> Control) {
        self.label = label()
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 12) {
            label
                .font(.system(size: 13))
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            control
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 40)
    }
}

private struct CardDivider: View {
    var body: some View {
        Rectangle()
            .fill(.primary.opacity(0.07))
            .frame(height: 0.75)
            .padding(.horizontal, 14)
    }
}

private struct InlineStatusBanner: View {
    let text: String
    let isError: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: isError ? "exclamationmark.circle.fill" : "info.circle.fill")
                .font(.system(size: 12))
            Text(text)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(isError ? .red : .secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

// MARK: - View Styling Helpers

private extension View {
    /// Concentric inner field (16pt card radius - 6pt visual inset = 10pt radius).
    func concentricInputField(isDark: Bool) -> some View {
        padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.primary.opacity(isDark ? 0.08 : 0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.primary.opacity(isDark ? 0.14 : 0.10), lineWidth: 0.75)
            )
    }

    @ViewBuilder
    func glassSecondaryButtonStyle() -> some View {
        if #available(macOS 26.0, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    func glassPrimaryButtonStyle() -> some View {
        if #available(macOS 26.0, *) {
            buttonStyle(.glassProminent)
                .tint(.orange)
        } else {
            buttonStyle(.borderedProminent)
                .tint(.orange)
        }
    }

    @ViewBuilder
    func softTopScrollEdge() -> some View {
        if #available(macOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }
}

// MARK: - Shortcut Recorder

/// Click, then press a function key or a combination containing ⌃, ⌥ or ⌘. Esc cancels.
private struct ShortcutRecorderField: View {
    let state: AppState
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            if !state.shortcutRegistered {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .help("该快捷键被其他应用占用")
            }
            if state.shortcut != .default && !recording {
                Button {
                    state.shortcut = .default
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("恢复默认快捷键（F9）")
                .accessibilityLabel("恢复默认快捷键")
            }
            Button(recording ? "按下快捷键…" : state.shortcut.display) {
                recording ? stop() : start()
            }
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .glassSecondaryButtonStyle()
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
