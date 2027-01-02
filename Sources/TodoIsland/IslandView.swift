import TodoIslandCore
import AppKit
import SwiftUI

/// The expanded island's look: one accent, three text levels, fixed radii and fills.
private enum IslandStyle {
    static let accent = Color.orange
    static let primary = Color.white.opacity(0.92)
    static let secondary = Color.white.opacity(0.55)
    static let tertiary = Color.white.opacity(0.35)
    static let rowRadius: CGFloat = 12
    static let cardRadius: CGFloat = 14
    static let hoverFill = 0.06
    static let pinnedFill = 0.10
    static let dragFill = 0.14
}

struct IslandView: View {
    let state: AppState
    let onToggle: () -> Void
    let onHover: (Bool) -> Void
    /// The island's laid-out height; the controller fits the panel to it.
    let onHeightChange: (CGFloat) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let layout = state.layout
        let expanded = state.isExpanded
        VStack(spacing: 0) {
            CollapsedBar(state: state)
                .frame(height: layout.barHeight)
                .contentShape(Rectangle())
                .onTapGesture(perform: onToggle)

            if expanded {
                ExpandedContent(state: state)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(width: expanded ? layout.expandedWidth : layout.collapsedWidth)
        .clipped()
        .background(
            IslandShell(
                topExtension: expanded ? 14 : 4,
                bottomRadius: expanded ? 24 : (layout.hasNotch ? 12 : 9),
                barHeight: layout.barHeight
            )
        )
        .onHover(perform: onHover)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeightChange($0) }
        // A fixed proposal keeps the island's layout independent of the panel, which is fitted to it.
        .frame(height: layout.expandedMaxHeight, alignment: .top)
        // minHeight 0 lets the root take the panel's height instead of the island's: a root taller than
        // the collapsed panel gets centered by NSHostingView, pushing the bar up off screen.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
        .transaction {
            if reduceMotion {
                $0.disablesAnimations = true
                $0.animation = nil
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Collapsed bar

private struct CollapsedBar: View {
    let state: AppState

    var body: some View {
        let layout = state.layout
        let wing = layout.wingWidth(expanded: state.isExpanded)
        HStack(spacing: 0) {
            leading
                .padding(.leading, 14)
                .frame(width: wing, alignment: .leading)
                .layoutPriority(1)
            if layout.hasNotch {
                Spacer(minLength: layout.notchWidth)
            } else {
                Spacer(minLength: 10)
            }
            trailing
                .padding(.trailing, 14)
                .frame(width: wing, alignment: .trailing)
        }
    }

    @ViewBuilder private var leading: some View {
        if state.isExpanded {
            Text("\(state.tasks.scope.title) · \(state.tasks.items.count) 项")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(IslandStyle.primary)
                .lineLimit(1)
        } else if let focus = state.focusItem {
            HStack(spacing: 5) {
                Image(systemName: state.pinnedItem != nil ? "scope" : "sparkle.magnifyingglass")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(IslandStyle.accent)
                MorphText(focus.title)
            }
        } else {
            HStack(spacing: 5) {
                AppIcon(path: state.activity.bundlePath, size: 15)
                MorphText(state.activity.isEmpty ? "TodoIsland" : state.activity.appName)
            }
        }
    }

    @ViewBuilder private var trailing: some View {
        if state.isExpanded {
            Button {
                if !state.isDraggingIsland { state.openSettings() }
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(IslandStyle.secondary)
            }
            .glassAction()
            .controlSize(.mini)
            .buttonBorderShape(.circle)
            .help("设置 · 展开快捷键 \(state.shortcut.display)")
            .accessibilityLabel("设置")
        } else if state.focusItem != nil {
            HStack(spacing: 5) {
                MorphText(state.activity.appName, font: .system(size: 11), color: .white.opacity(0.6))
                AppIcon(path: state.activity.bundlePath, size: 14)
            }
        } else {
            MorphText(state.activity.detail, font: .system(size: 11), color: .white.opacity(0.6))
        }
    }
}

// MARK: - Expanded content

private struct ExpandedContent: View {
    let state: AppState

    var body: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: 0) { content }
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            ActivityCard(state: state)
            // A long list would hide the settings slider under the always-on-top panel.
            if !state.previewingExpandedWidth {
                PermissionHints(state: state)
                TaskRowsView(state: state)
                AddTaskField(state: state)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }
}

/// Current app and the reminder it seems to match; outlined in the accent when there is a match.
private struct ActivityCard: View {
    let state: AppState

    var body: some View {
        let activity = state.activity
        let matched = state.matchedItem
        let shape = RoundedRectangle(cornerRadius: IslandStyle.cardRadius, style: .continuous)
        HStack(spacing: 10) {
            AppIcon(path: activity.bundlePath, size: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(activity.isEmpty ? "正在识别…" : activity.appName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(IslandStyle.primary)
                        .layoutPriority(1)
                    if !activity.detail.isEmpty, activity.detail != activity.appName {
                        Text("· " + activity.detail)
                            .font(.system(size: 11))
                            .foregroundStyle(IslandStyle.secondary)
                    }
                }
                .lineLimit(1)
                if let matched {
                    Text("正在做：\(matched.title)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(IslandStyle.accent)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.white.opacity(0.05), in: shape)
        .overlay(shape.strokeBorder(IslandStyle.accent.opacity(matched == nil ? 0 : 0.55), lineWidth: 1))
        .opacity(matched == nil ? 0.7 : 1)
        .help("识别方式：" + (state.mode == .ocr ? "OCR" : "应用 + 窗口标题"))
        .animation(IslandAnimation.micro, value: matched?.id)
    }
}

private struct PermissionHints: View {
    let state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if state.tasks.access == .denied {
                if state.tasks.kind == .reminders {
                    hint("未获得“提醒事项”完全访问权限", pane: .reminders)
                } else {
                    Button {
                        state.openSettings()
                    } label: {
                        Label("连接 Google Tasks 后才会显示任务", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.yellow)
                    }
                    .glassAction()
                    .controlSize(.small)
                }
            }
            if !state.accessibilityTrusted {
                hint("授予“辅助功能”权限以读取窗口标题", pane: .accessibility)
            }
            if state.mode == .ocr && !state.screenCaptureGranted {
                hint("OCR 需要“屏幕录制”权限", pane: .screenCapture)
            }
            if !state.shortcutRegistered {
                Text("快捷键 \(state.shortcut.display) 被其他应用占用，请在设置中重新录制")
                    .font(.system(size: 11))
                    .foregroundStyle(.yellow)
            }
            if let error = state.tasks.lastError {
                Text(error).font(.system(size: 11)).foregroundStyle(.red)
            }
        }
    }

    private func hint(_ text: String, pane: Permissions.Pane) -> some View {
        Button {
            Permissions.open(pane)
        } label: {
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.yellow)
        }
        .glassAction()
        .controlSize(.small)
    }
}

private struct TaskRowsView: View {
    let state: AppState

    var body: some View {
        let tasks = state.tasks
        if tasks.items.isEmpty && (tasks.sectionTags.isEmpty || tasks.access != .granted) {
            Text(tasks.access == .granted
                ? "没有未完成的条目"
                : (tasks.kind == .reminders ? "等待提醒事项授权…" : "未连接 Google Tasks"))
                .font(.system(size: 12))
                .foregroundStyle(IslandStyle.secondary)
                .frame(maxWidth: .infinity, minHeight: 60)
        } else {
            TaskList(state: state, items: tasks.items, sections: tasks.sections)
        }
    }
}

/// Pointer updates invalidate only this child, not the section/tag calculation above.
private struct TaskList: View {
    let state: AppState
    let items: [TodoItem]
    let sections: [TodoSection]
    let showsList: Bool
    let rowIDs: [String]
    private let layout: Layout

    init(state: AppState, items: [TodoItem], sections: [TodoSection]) {
        self.state = state
        self.items = items
        self.sections = sections
        showsList = items.contains { $0.listTitle != items.first?.listTitle }
        rowIDs = items.map(\.rowID)
        let editing = state.editingID.flatMap { id in items.firstIndex { $0.id == id } }
        layout = Self.layout(sections, editing: editing)
    }
    private static let rowHeight: CGFloat = 42
    /// The row being edited also holds a title of up to two lines and a notes field of up to three.
    private static let editRowHeight: CGFloat = 96
    private static let headerHeight: CGFloat = 26
    private static let emptyHeight: CGFloat = 30

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // SwiftUI also resets this when a gesture is cancelled without calling onEnded.
    @GestureState private var drag: (id: String, index: Int, offset: CGFloat)?
    @State private var viewport: CGRect?
    /// The list got less height than its rows need and scrolls.
    @State private var overflows = false

    /// Where a dragged row would land: `position` among section `section`'s items after the move.
    private struct Drop: Equatable {
        let section: Int
        let position: Int
    }

    /// Content y of each row top and each insertion boundary, for hit-testing a drag.
    private struct Layout {
        struct Slot {
            let drop: Drop
            let y: CGFloat
        }
        var rowTop: [CGFloat] = []
        var slots: [Slot] = []
        var height: CGFloat = 0
    }

    var body: some View {
        let source = drag.flatMap { drag in
            items.indices.contains(drag.index) && items[drag.index].id == drag.id
                ? drag.index : items.firstIndex { $0.id == drag.id }
        }
        let from = source.flatMap { source in sections.firstIndex { $0.range.contains(source) } }
        let drop = source.flatMap { dropTarget(from: $0, offset: drag?.offset ?? 0, in: sections, layout: layout) }
        // Inside its own section the other rows slide to make room; across sections a line marks the slot.
        let target = drop.flatMap { $0.section == from ? sections[$0.section].range.lowerBound + $0.position : nil }
        let crossDrop = drop.flatMap { $0.section == from ? nil : $0 }
        let lineY = crossDrop.flatMap { drop in
            let range = sections[drop.section].range
            guard !range.isEmpty else { return nil as CGFloat? }
            return layout.rowTop[range.lowerBound] + CGFloat(drop.position) * Self.rowHeight
        }
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(sections.indices, id: \.self) { sectionIndex in
                    let section = sections[sectionIndex]
                    let isTarget = crossDrop?.section == sectionIndex
                    if let title = section.title {
                        SectionHeader(title: title, count: section.range.count, isTarget: isTarget)
                            .frame(height: Self.headerHeight)
                    }
                    if section.range.isEmpty {
                        EmptySectionSlot(isTarget: isTarget)
                            .frame(height: Self.emptyHeight)
                    }
                    ForEach(section.range.lazy.map { ($0, items[$0]) }, id: \.1.rowID) { index, item in
                        row(item, index: index, showsList: showsList, source: source, target: target)
                    }
                }
            }
            .onGeometryChange(for: CGRect?.self) { proxy in
                drag == nil ? nil : proxy.bounds(of: .scrollView)
            } action: {
                viewport = $0
            }
            // Completed rows collapse and added rows slide in. In-section drops commit in a
            // transaction with animations disabled, which this doesn't override.
            .animation(reduceMotion ? nil : IslandAnimation.reorder, value: rowIDs)
            .overlay(alignment: .topLeading) {
                if let lineY {
                    Capsule()
                        .fill(IslandStyle.accent)
                        .frame(height: 2)
                        .padding(.horizontal, 8)
                        .offset(y: lineY - 1)
                }
            }
        }
        .scrollIndicators(.never)
        // Takes what the island's height cap leaves, never more than the rows need.
        .frame(maxHeight: layout.height)
        .onGeometryChange(for: Bool.self) {
            $0.size.height < layout.height - 0.5
        } action: {
            overflows = $0
        }
        .overlay(alignment: .top) { if overflows { IslandScrollEdge(bottom: false) } }
        .overlay(alignment: .bottom) { if overflows { IslandScrollEdge(bottom: true) } }
    }

    private func row(_ item: TodoItem, index: Int, showsList: Bool, source: Int?, target: Int?) -> some View {
        let isDragged = index == source
        let displacement = shift(index, source: source, target: target)
        let offset = isDragged ? dragOffset(drag?.offset ?? 0, source: index, layout: layout) : 0
        return TodoRow(
            item: item,
            // The section markers the island writes are shown as sections, not as notes.
            sectionTags: state.tasks.sectionTags,
            showsList: showsList,
            isPinned: state.pinnedID == item.id,
            isMatched: state.matchedID == item.id,
            isDragged: isDragged,
            isEditing: state.editingID == item.id,
            text: Binding(get: { state.editingText }, set: { state.editingText = $0 }),
            notesText: Binding(get: { state.editingNotes }, set: { state.editingNotes = $0 }),
            onComplete: { state.complete(item) },
            onPin: { state.togglePin(item) },
            onRowClick: { state.togglePin(item, fromRow: true) },
            onBeginEdit: { state.beginEditing(item) },
            onDoubleClick: { state.editFromDoubleClick(item) },
            onCommitEdit: { state.commitEditing() },
            showsDuePicker: state.duePickerID == item.id,
            // Closing must not clear a picker another row just opened.
            onDuePicker: { open in
                if open {
                    state.duePickerID = item.id
                } else if state.duePickerID == item.id {
                    state.duePickerID = nil
                }
            },
            onSetDue: { state.setDue(item, to: $0) }
        )
        .frame(height: state.editingID == item.id ? Self.editRowHeight : Self.rowHeight)
        .offset(y: displacement)
        .animation(reduceMotion ? nil : IslandAnimation.reorder, value: displacement)
        .offset(y: offset)
        .zIndex(isDragged ? 1 : 0)
        .transition(.opacity.combined(with: .offset(y: 6)))
        // Dragging inside the title field selects text, so an editing row doesn't reorder.
        .gesture(reorderGesture(item.id, index: index), including: state.editingID == nil ? .all : .subviews)
    }

    /// `editing`: index of the row being edited, which is taller to fit the notes field.
    private static func layout(_ sections: [TodoSection], editing: Int?) -> Layout {
        var layout = Layout()
        var y: CGFloat = 0
        for (sectionIndex, section) in sections.enumerated() {
            if section.title != nil { y += headerHeight }
            if section.range.isEmpty {
                layout.slots.append(.init(drop: Drop(section: sectionIndex, position: 0), y: y + emptyHeight / 2))
                y += emptyHeight
                continue
            }
            for (position, index) in section.range.enumerated() {
                layout.slots.append(.init(drop: Drop(section: sectionIndex, position: position), y: y))
                layout.rowTop.append(y)
                y += index == editing ? editRowHeight : rowHeight
            }
            layout.slots.append(.init(drop: Drop(section: sectionIndex, position: section.range.count), y: y))
        }
        layout.height = y
        return layout
    }

    // Keep the preview and the release hit test on the same visible row.
    private func dragOffset(_ translation: CGFloat, source: Int, layout: Layout) -> CGFloat {
        let origin = layout.rowTop[source]
        let top = max(layout.slots[0].y, viewport?.minY ?? 0)
        let bottom = min(layout.height, viewport?.maxY ?? layout.height) - Self.rowHeight
        return max(top, min(origin + translation, bottom)) - origin
    }

    /// The insertion boundary nearest the dragged row's leading edge, so a row moves once it has
    /// travelled half a row.
    private func dropTarget(from source: Int, offset: CGFloat, in sections: [TodoSection], layout: Layout) -> Drop? {
        guard let from = sections.firstIndex(where: { $0.range.contains(source) }),
              layout.rowTop.indices.contains(source) else { return nil }
        let offset = dragOffset(offset, source: source, layout: layout)
        let edge = layout.rowTop[source] + offset + (offset > 0 ? Self.rowHeight : 0)
        // Slots are sorted. At an exact midpoint prefer the earlier slot, as on release.
        var low = 0
        var high = layout.slots.count - 1
        while low < high {
            let mid = (low + high) / 2
            if edge > (layout.slots[mid].y + layout.slots[mid + 1].y) / 2 {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let nearest = layout.slots[low].drop
        // Boundaries below the dragged row in its own section still count it; it leaves that slot.
        if nearest.section == from, nearest.position > source - sections[from].range.lowerBound {
            return Drop(section: from, position: nearest.position - 1)
        }
        return nearest
    }

    /// Rows between the dragged row and its target slide one slot to make room.
    private func shift(_ index: Int, source: Int?, target: Int?) -> CGFloat {
        guard let source, let target else { return 0 }
        if source < target, index > source, index <= target { return -Self.rowHeight }
        if source > target, index < source, index >= target { return Self.rowHeight }
        return 0
    }

    private func reorderGesture(_ id: String, index: Int) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .updating($drag) { value, drag, _ in
                drag = (id, index, value.translation.height)
            }
            .onEnded { value in
                let tasks = state.tasks
                let sections = tasks.sections
                guard let source = tasks.items.firstIndex(where: { $0.id == id }),
                      let from = sections.firstIndex(where: { $0.range.contains(source) }),
                      // Rows can't be dragged while one is being edited, so no row is taller.
                      let drop = dropTarget(from: source, offset: value.translation.height, in: sections,
                                            layout: Self.layout(sections, editing: nil))
                else { return }
                if drop.section == from {
                    // Rows already sit at their final slots via offsets; swapping data and clearing
                    // offsets in one non-animated transaction keeps them visually still.
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        tasks.move(id, toSection: drop.section, position: drop.position)
                    }
                } else {
                    withAnimation(reduceMotion ? nil : IslandAnimation.reorder) {
                        tasks.move(id, toSection: drop.section, position: drop.position)
                    }
                }
            }
    }
}

private struct SectionHeader: View {
    let title: String
    let count: Int
    let isTarget: Bool

    var body: some View {
        HStack(spacing: 0) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(isTarget ? IslandStyle.accent : IslandStyle.secondary)
            if count > 0 {
                Text(" · \(count)")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(IslandStyle.tertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, 5)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct EmptySectionSlot: View {
    let isTarget: Bool

    var body: some View {
        Text("拖一条到这里开始")
            .font(.system(size: 11))
            .foregroundStyle(isTarget ? IslandStyle.accent : IslandStyle.tertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isTarget ? IslandStyle.accent : .white.opacity(0.12),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                    )
            )
    }
}

private struct TodoRow: View {
    let item: TodoItem
    /// Notes to show, with the island's section markers removed.
    let sectionTags: [String]
    /// Whether the subtitle names the reminder's list (only when rows come from several lists).
    let showsList: Bool
    let isPinned: Bool
    let isMatched: Bool
    let isDragged: Bool
    let isEditing: Bool
    let text: Binding<String>
    let notesText: Binding<String>
    let onComplete: () -> Void
    let onPin: () -> Void
    let onRowClick: () -> Void
    let onBeginEdit: () -> Void
    /// Second click of a double-click: undo the first click's pin, then edit.
    let onDoubleClick: () -> Void
    let onCommitEdit: () -> Void
    /// Whether this row's due-date popover is open.
    let showsDuePicker: Bool
    let onDuePicker: (Bool) -> Void
    let onSetDue: (Date?) -> Void

    @State private var hovering = false
    @State private var hoveringCheck = false
    @State private var checked = false
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        HStack(spacing: 10) {
            checkbox

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    if isEditing {
                        editor
                    } else {
                        Text(item.title)
                            .font(.system(size: 13, weight: isPinned ? .semibold : .regular))
                            .foregroundStyle(checked ? IslandStyle.tertiary : IslandStyle.primary)
                            .strikethrough(checked)
                            .lineLimit(1)
                        let notes = NoteTags.removing(sectionTags, from: item.notes)
                        if let subtitle = subtitle(notes: notes) {
                            Text(subtitle)
                                .font(.system(size: 11))
                                .foregroundStyle(IslandStyle.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .help(notes ?? "")
                        }
                    }
                }
                Spacer(minLength: 0)
                if !isEditing { trailing }
            }
            .accessibilityElement(children: isEditing ? .contain : .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: isPinned ? "取消当前任务" : "设为当前任务", onPin)
            .accessibilityAction(named: "编辑") { onBeginEdit() }
            .help((isPinned ? "取消“当前任务”" : "设为当前任务") + " · 双击编辑标题和备注")
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(maxHeight: .infinity)
        .background {
            if isDragged, let library = IslandGraphics.library {
                Rectangle()
                    .fill(library.islandLift(.boundingRect, .float4(12, IslandStyle.rowRadius, CGFloat(background), displayScale)))
                    .padding(-12)
            } else {
                RoundedRectangle(cornerRadius: IslandStyle.rowRadius, style: .continuous)
                    .fill(.white.opacity(background))
                    .shadow(color: .black.opacity(isDragged ? 0.5 : 0), radius: isDragged ? 8 : 0, y: 3)
            }
        }
        // The whole rounded row is the hit area, not just the text; the checkbox and scope buttons
        // inside still take their own clicks.
        .contentShape(RoundedRectangle(cornerRadius: IslandStyle.rowRadius, style: .continuous))
        // A tap gesture (not a Button) so a drag that ends over the row doesn't toggle the pin.
        .onTapGesture(perform: tapped)
        .overlay(alignment: .leading) {
            // The current task is marked by a short accent bar on the row's leading edge.
            if isPinned {
                Capsule()
                    .fill(IslandStyle.accent)
                    .frame(width: 2.5, height: 18)
                    .padding(.leading, 2)
            }
        }
        .opacity(checked ? 0.6 : 1)
        .onHover { hovering = $0 }
        .animation(IslandAnimation.micro, value: hovering)
        .animation(IslandAnimation.micro, value: isDragged)
        .animation(IslandAnimation.micro, value: isPinned)
    }

    private var background: Double {
        if isDragged { return IslandStyle.dragFill }
        if isPinned { return IslandStyle.pinnedFill }
        return hovering ? IslandStyle.hoverFill : 0
    }

    private func tapped() {
        guard !isEditing else { return }
        switch NSApp.currentEvent?.clickCount ?? 1 {
        case 1:
            onRowClick()
        case 2:
            onDoubleClick()
        default:
            break
        }
    }

    /// Thin ring in the list's color; hovering previews the check.
    private var checkbox: some View {
        Button {
            withAnimation(IslandAnimation.micro) { checked = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: onComplete)
        } label: {
            ZStack {
                if checked {
                    Circle().fill(IslandStyle.accent)
                } else {
                    Circle().strokeBorder(item.listColor, lineWidth: 1.5)
                }
                if checked || hoveringCheck {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .heavy))
                        .foregroundStyle(checked ? Color.black : item.listColor.opacity(0.7))
                }
            }
            .frame(width: 17, height: 17)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hoveringCheck = $0 }
        .accessibilityLabel("完成 \(item.title)")
    }

    /// Pin state, then the due date as a chip at the far end.
    private var trailing: some View {
        HStack(spacing: 6) {
            if isPinned {
                Image(systemName: "scope").foregroundStyle(IslandStyle.accent)
            } else if hovering && !isDragged {
                Button(action: onPin) {
                    Image(systemName: "scope").foregroundStyle(IslandStyle.secondary)
                }
                .glassAction()
                .controlSize(.mini)
                .buttonBorderShape(.circle)
                .help("设为当前任务")
                .accessibilityHidden(true)
            } else if isMatched {
                Image(systemName: "sparkle.magnifyingglass").foregroundStyle(IslandStyle.accent.opacity(0.8))
            }
            if let due = item.due {
                dueChip(due)
            } else if (hovering && !isDragged) || showsDuePicker {
                dueChip(nil)
            }
        }
        .font(.system(size: 11, weight: .semibold))
    }

    /// Date chip at the far end; clicking it opens the picker. Undated rows show it on hover.
    private func dueChip(_ due: Date?) -> some View {
        let color = due.map { _ in
            item.isOverdue ? Color.red : (item.isDueToday ? IslandStyle.accent : IslandStyle.secondary)
        } ?? IslandStyle.secondary
        let text = due.map { Self.dueText($0, hasTime: item.dueHasTime) }
        return Button {
            onDuePicker(!showsDuePicker)
        } label: {
            Group {
                if let text {
                    Text(text)
                } else {
                    Image(systemName: "calendar.badge.plus")
                        .font(.system(size: 10, weight: .semibold))
                }
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(color)
        }
        .glassAction()
        .controlSize(.mini)
        .buttonBorderShape(.capsule)
        .help(text == nil ? "设置截止日期" : "修改截止日期")
        .accessibilityLabel(text.map { "截止日期 " + $0 } ?? "设置截止日期")
        // The island sits on the top screen edge, so the popover opens below the chip.
        .popover(isPresented: Binding(get: { showsDuePicker }, set: onDuePicker), arrowEdge: .top) {
            DueDatePicker(current: item.due, onPick: onSetDue)
        }
    }

    private var editor: some View {
        TaskEditor(title: text, notes: notesText, commit: onCommitEdit)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    /// List name (only across several lists) and the notes on one line; nil when both are empty.
    private func subtitle(notes: String?) -> String? {
        let parts = [showsList ? item.listTitle : nil, Self.oneLine(notes)].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Notes squeezed to one line for the subtitle; nil when blank.
    private static func oneLine(_ notes: String?) -> String? {
        guard let notes else { return nil }
        let line = notes.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        return line.isEmpty ? nil : line
    }

    private static func dueText(_ date: Date, hasTime: Bool) -> String {
        let cal = Calendar.current
        let time = hasTime ? " " + date.formatted(date: .omitted, time: .shortened) : ""
        if cal.isDateInToday(date) { return "今天" + time }
        if cal.isDateInTomorrow(date) { return "明天" + time }
        if cal.isDateInYesterday(date) { return "昨天" + time }
        return date.formatted(.dateTime.month(.defaultDigits).day()) + time
    }
}

/// Quick days plus a month page, opened from a row's date chip. Picking applies at once and closes.
/// Drawn by hand: the system graphical DatePicker has a fixed small size and its own boxed look.
private struct DueDatePicker: View {
    let current: Date?
    let onPick: (Date?) -> Void

    /// Any day inside the month on display.
    @State private var month: Date

    private let calendar = Calendar.current
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    init(current: Date?, onPick: @escaping (Date?) -> Void) {
        self.current = current
        self.onPick = onPick
        _month = State(initialValue: current ?? .now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                quick("今天", DueDates.today())
                quick("明天", DueDates.tomorrow())
                quick("下周", DueDates.nextWeek())
            }
            Divider().opacity(0.5)
            monthHeader
            monthGrid
            if current != nil {
                Button {
                    onPick(nil)
                } label: {
                    Label("清除日期", systemImage: "xmark.circle")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(IslandStyle.secondary)
                        .frame(maxWidth: .infinity)
                }
                .glassAction()
            }
        }
        .padding(12)
        .frame(width: 252)
        .environment(\.colorScheme, .dark)
    }

    private func isSelected(_ day: Date) -> Bool {
        current.map { calendar.isDate($0, inSameDayAs: day) } ?? false
    }

    /// Title plus weekday and date, so "下周" is never ambiguous.
    private func quick(_ title: String, _ day: Date) -> some View {
        let selected = isSelected(day)
        return Button {
            onPick(day)
        } label: {
            VStack(spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(selected ? IslandStyle.accent : IslandStyle.primary)
                Text(day.formatted(.dateTime.weekday(.abbreviated)) + " " + day.formatted(.dateTime.month(.defaultDigits).day()))
                    .font(.system(size: 10))
                    .foregroundStyle(IslandStyle.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
        }
        .glassAction()
        .buttonBorderShape(.roundedRectangle(radius: 10))
        .controlSize(.small)
    }

    private var monthHeader: some View {
        HStack(spacing: 2) {
            Text(month.formatted(.dateTime.year().month(.wide)))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(IslandStyle.primary)
            Spacer(minLength: 0)
            pageButton("chevron.left", by: -1, label: "上个月")
            pageButton("chevron.right", by: 1, label: "下个月")
        }
        .padding(.horizontal, 4)
    }

    private func pageButton(_ symbol: String, by months: Int, label: String) -> some View {
        Button {
            month = calendar.date(byAdding: .month, value: months, to: month) ?? month
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(IslandStyle.secondary)
        }
        .glassAction()
        .buttonBorderShape(.circle)
        .controlSize(.small)
        .accessibilityLabel(label)
    }

    private var monthGrid: some View {
        let page = DueDates.monthPage(containing: month, calendar: calendar)
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let shift = calendar.firstWeekday - 1
        let weekdays = Array(symbols[shift...] + symbols[..<shift])
        let today = DueDates.today()
        return LazyVGrid(columns: columns, spacing: 2) {
            ForEach(Array(weekdays.enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(IslandStyle.tertiary)
                    .frame(height: 18)
            }
            ForEach(0..<page.leading, id: \.self) { _ in
                Color.clear.frame(height: 30)
            }
            ForEach(page.days, id: \.self) { day in
                DayCell(
                    number: calendar.component(.day, from: day),
                    isSelected: isSelected(day),
                    isToday: day == today,
                    isPast: day < today
                ) { onPick(day) }
            }
        }
    }
}

private struct DayCell: View {
    let number: Int
    let isSelected: Bool
    let isToday: Bool
    let isPast: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text("\(number)")
                .font(.system(size: 12, weight: isSelected || isToday ? .semibold : .regular, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(foreground)
                .frame(width: 28, height: 28)
                .background(Circle().fill(fill))
                .overlay(Circle().strokeBorder(IslandStyle.accent.opacity(isToday && !isSelected ? 0.6 : 0), lineWidth: 1))
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(IslandAnimation.micro, value: hovering)
    }

    private var foreground: Color {
        if isSelected { return .black }
        if isToday { return IslandStyle.accent }
        return isPast ? IslandStyle.tertiary : IslandStyle.primary
    }

    private var fill: Color {
        if isSelected { return IslandStyle.accent }
        return .white.opacity(hovering ? 0.12 : 0)
    }
}

private struct AddTaskField: View {
    let state: AppState
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(focused ? IslandStyle.accent : IslandStyle.secondary)
            TextField("新任务", text: $text, axis: .vertical)
                .lineLimit(1...3)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(IslandStyle.primary)
                .focused($focused)
                .onSubmit {
                    state.add(title: text)
                    text = ""
                    // Stay in the field so several tasks can be added in a row.
                    focused = true
                }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.white.opacity(focused ? 0.10 : 0.06), in: fieldShape)
        .overlay(fieldShape.strokeBorder(IslandStyle.accent.opacity(focused ? 0.5 : 0), lineWidth: 1))
        .animation(IslandAnimation.micro, value: focused)
        .disabled(state.tasks.access != .granted)
    }
}

private extension AddTaskField {
    /// A pill on one line that stays rounded, not a stretched capsule, once Shift-Return adds lines.
    var fieldShape: RoundedRectangle { RoundedRectangle(cornerRadius: 17, style: .continuous) }
}

// MARK: - Small pieces

struct AppIcon: View {
    let path: String?
    let size: CGFloat

    @MainActor private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        return cache
    }()

    var body: some View {
        if let path {
            Image(nsImage: Self.icon(for: path))
                .resizable()
                .frame(width: size, height: size)
        } else {
            Image(systemName: "app.dashed")
                .font(.system(size: size * 0.8))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: size, height: size)
        }
    }

    @MainActor private static func icon(for path: String) -> NSImage {
        if let cached = cache.object(forKey: path as NSString) { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(image, forKey: path as NSString)
        return image
    }
}
