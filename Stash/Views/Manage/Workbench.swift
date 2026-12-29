//
//  BookmarkList.swift
//  Stash
//
//  Created by Yan Meng on 2025/12/16.
//

import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

extension ManageView {
    struct Workbench: View {
        @StateObject var viewModel: WorkbenchViewModel

        var body: some View {
            Sheet()
                .searchable(text: $viewModel.search, placement: .toolbar)
                .toolbar {
                    Toolbar(hierarchy: $viewModel.hierarchy,
                            title: viewModel.title,
                            groupCount: viewModel.groupCount,
                            bookmarkCount: viewModel.bookmarkCount,
                            selectedCount: viewModel.selection.count,
                            visibleCount: viewModel.rows.count,
                            hashtags: viewModel.hashtags,
                            hashtagFilter: $viewModel.hashtagFilter,
                            creating: $viewModel.creating,
                            onAdd: { viewModel.requestCreate($0) },
                            onDelete: { viewModel.requestDelete() })
                }
                .sheet(item: $viewModel.creating) { request in
                    SwiftUI.Group {
                        switch request.type {
                        case .bookmark:
                            BookmarkEditor(viewModel: BookmarkEditorViewModel(mode: .create(request.parentId),
                                                                              housekeeper: viewModel.housekeeper,
                                                                              dominator: Dominator(),
                                                                              onCreate: { [weak viewModel] in viewModel?.didCreate($0) }))
                        case .directory:
                            GroupEditor(viewModel: GroupEditorViewModel(mode: .create(request.parentId),
                                                                        housekeeper: viewModel.housekeeper,
                                                                        onCreate: { [weak viewModel] in viewModel?.didCreate($0) }))
                        }
                    }
                    .frame(width: 400)
                }
                .environmentObject(viewModel)
                .environmentObject(viewModel.housekeeper)
                .alert("Error", isPresented: Binding(
                    get: { viewModel.error != nil },
                    set: { if !$0 { viewModel.error = nil } }
                )) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(viewModel.error?.localizedDescription ?? "")
                }
                .alert(
                    viewModel.pendingDeletion.map { viewModel.deletionPrompt($0).title } ?? "",
                    isPresented: Binding(
                        get: { viewModel.pendingDeletion != nil },
                        set: { if !$0 { viewModel.pendingDeletion = nil } }
                    ),
                    presenting: viewModel.pendingDeletion
                ) { ids in
                    Button("Delete", role: .destructive) {
                        viewModel.delete(ids)
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { ids in
                    Text(viewModel.deletionPrompt(ids).message)
                }
                .alert(
                    viewModel.pendingOpen.map { "Open \($0.count) bookmarks?" } ?? "",
                    isPresented: Binding(
                        get: { viewModel.pendingOpen != nil },
                        set: { if !$0 { viewModel.pendingOpen = nil } }
                    ),
                    presenting: viewModel.pendingOpen
                ) { ids in
                    Button("Open") {
                        viewModel.open(ids)
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { _ in
                    Text("Each bookmark opens in its own tab or app.")
                }
        }
    }
}

struct RowFrameKey: PreferenceKey {
    static var defaultValue: [Int: Anchor<CGRect>] = [:]
    
    static func reduce(value: inout [Int: Anchor<CGRect>],
                       nextValue: () -> [Int: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

fileprivate extension ManageView.Workbench {
    private struct Sheet: View {
        @EnvironmentObject var viewModel: WorkbenchViewModel
        @EnvironmentObject private var dragSession: DragSession
        @State private var drag: WorkbenchViewModel.Row?
        /// Ids being dragged, in visual order (topmost only). More than one for a multi-row drag.
        @State private var dragIds: [UUID] = []
        @State private var width1: CGFloat = Constant.initialWidth1
        @State private var width2: CGFloat = Constant.initialWidth2
        @State private var width3: CGFloat = Constant.initialWidth3
        @State private var dragTarget: (Int, DragPosition, UUID)?
        
        /// Window is key and no text field is editing: selected rows draw emphasized (blue), like Finder.
        @State private var listActive = false
        /// Row whose editor popover is shown (Return on a single selection, or "Edit").
        @State private var editingId: UUID?
        
        private enum ScrollTarget {
            static let headerId = "workbench.header"
        }
        
        var body: some View {
            VStack(spacing: 0) {
                GeometryReader { gproxy in
                    ScrollViewReader { sproxy in
                        ScrollView([.vertical, .horizontal]) {
                            VStack(spacing: 0) {
                                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                                    Section(
                                        header: Header(
                                            width1: $width1,
                                            width2: $width2,
                                            min1: Constant.minWidth1,
                                            min2: Constant.minWidth2,
                                            total: max(totalWidth, gproxy.size.width)
                                        )
                                        .id(ScrollTarget.headerId)
                                    )
                                    {
                                        let menuSummary = viewModel.menuSummary()
                                        ForEach(Array(viewModel.rows.enumerated()), id: \.element.id) { index, row in
                                            Row(
                                                index: index,
                                                row: row,
                                                drag: $drag,
                                                dragIds: $dragIds,
                                                isSelected: viewModel.selection.contains(row.id),
                                                listActive: listActive,
                                                menuSummary: menuSummary,
                                                presentEditor: Binding(
                                                    get: { editingId == row.id },
                                                    set: { editingId = $0 ? row.id : (editingId == row.id ? nil : editingId) }
                                                ),
                                                width1: width1,
                                                width2: width2,
                                                totalWidth: max(totalWidth, gproxy.size.width),
                                                search: viewModel.search,
                                                onDrop: { id, subjectId, position in
                                                    let ids = dragIds.count > 1 ? dragIds : [subjectId]
                                                    dragIds = []
                                                    dragSession.end()
                                                    // #49: `_propose` already forbids this; guard in case AppKit still delivers the drop.
                                                    guard !viewModel.filtering else {
                                                        dragTarget = nil
                                                        return
                                                    }
                                                    viewModel.move(ids, relativeTo: id, position: position)
                                                    
                                                    Task { @MainActor in
                                                        try? await Task.sleep(for: .milliseconds(250))
                                                        dragTarget = nil
                                                    }
                                                },
                                                cascade: { id, subjectId in
                                                    viewModel.cascade(from: subjectId, to: id)
                                                },
                                                indentColor: { index in
                                                    viewModel.indentColor(index)
                                                },
                                                dragTarget: $dragTarget,
                                                onUngroup: { viewModel.ungroup($0) },
                                                onToggle: { id in
                                                    withAnimation(.easeInOut(duration: 0.25)) {
                                                        viewModel.toggle(id)
                                                    }
                                                }
                                            )
                                            .id(row.id)
                                            .anchorPreference(
                                                key: RowFrameKey.self,
                                                value: .bounds
                                            ) {
                                                [index: $0]
                                            }
                                        }
                                    }
                                }
                                // Animate reorder even when `rows` is updated asynchronously via Combine.
                                .animation(.easeInOut(duration: 0.25), value: viewModel.rows.map(\.id))
                                // Clicking empty space below the rows clears the selection (Finder).
                                Color.clear
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        viewModel.selection.clear()
                                    }
                                    .contextMenu {
                                        // #20: only when there are no entries at all; always creates at root.
                                        if viewModel.isEmpty {
                                            Button("New Bookmark") {
                                                viewModel.requestCreate(.bookmark, parentId: nil)
                                            }
                                            .keyboardShortcut("n", modifiers: .command)
                                            Button("New Group") {
                                                viewModel.requestCreate(.directory, parentId: nil)
                                            }
                                            .keyboardShortcut("n", modifiers: [.shift, .command])
                                        }
                                    }
                            }
                            .frame(minHeight: gproxy.size.height)
                        }
                        .background(ListKeyMonitor(isActive: $listActive, onKey: handleKey))
                        .onChange(of: viewModel.selection.cursor) { _, newValue in
                            guard let id = newValue else { return }
                            DispatchQueue.main.async {
                                withAnimation(.easeInOut(duration: 0.12)) {
                                    if id == viewModel.rows.first?.id {
                                        sproxy.scrollTo(ScrollTarget.headerId, anchor: .top)
                                    } else if id == viewModel.rows.last?.id {
                                        sproxy.scrollTo(id, anchor: .bottom)
                                    } else {
                                        sproxy.scrollTo(id)
                                    }
                                }
                            }
                        }
                    }
                    .onChange(of: gproxy.size.width) { _, newWidth in
                        let delta = newWidth - totalWidth
                        if delta != 0 {
                            let proposed = width1 + delta
                            width1 = max(Constant.minWidth1, proposed)
                        }
                    }
                }
                .onChange(of: dragSession.current) { _, current in
                    // A drop elsewhere (e.g. onto a Sidebar group) ends the session; drop our copy too.
                    if current == nil {
                        drag = nil
                        dragIds = []
                    }
                }
                .overlayPreferenceValue(RowFrameKey.self) { anchors in
                    GeometryReader { proxy in
                        if let index = dragTarget?.0,
                           let position = dragTarget?.1,
                           let id = dragTarget?.2,
                           let anchor = anchors[index] {
                            let frame = proxy[anchor]
                            switch position {
                            case .before, .after:
                                // Indented to the anchor's depth: "after the group's last child" and
                                // "before the group's next sibling" share a y, the indent tells them apart.
                                let level = index < viewModel.rows.count ? viewModel.rows[index].level : 0
                                let indent = min(Constant.leading1 + CGFloat(level) * Constant.indentWidth, frame.width)
                                _indicator1()
                                    .frame(width: frame.width - indent)
                                    .position(
                                        x: frame.minX + indent + (frame.width - indent) / 2,
                                        y: position == .before ? frame.minY : frame.maxY
                                    )
                                    .zIndex(1)
                            case .in:
                                _indicator2(childCount: viewModel.strideCount(id))
                                    .frame(
                                        width: proxy.size.width,
                                        height: proxy.size.height,
                                        alignment: .topLeading
                                    )
                                    .offset(
                                        x: 0,
                                        y: frame.minY
                                    )
                                    .zIndex(1)
                            }
                        }
                    }
                }

                Divider()
                TraceBar(segments: viewModel.traceSegments,
                            onSelect: { viewModel.selectTraceSegment($0) })
            }
            .background(Color(NSColor.controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color.gray.opacity(0.25), lineWidth: 0.5)
                )
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }

        private func _indicator1() -> some View {
            HStack(spacing: 0) {
                Circle()
                    .strokeBorder(Color.accentColor, lineWidth: Constant.dragIndicatorHeight)
                    .frame(width: Constant.dragIndicatorDot, height: Constant.dragIndicatorDot)
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(height: Constant.dragIndicatorHeight)
            }
            .allowsHitTesting(false)
        }
        
        private func _indicator2(childCount: Int) -> some View {
            Rectangle()
                .fill(Color.accentColor.opacity(0.3))
                .frame(height: (Double(childCount) + 1) * Constant.rowHeight)
                .allowsHitTesting(false)
        }
        
        private var totalWidth: CGFloat {
            width1 + width2 + width3 + Constant.resizerWidth * 2
        }

        /// Finder-style list keys. Returns true when handled (the event is then swallowed,
        /// so e.g. ⌘A selects rows instead of reaching the main menu).
        private func handleKey(_ event: NSEvent) -> Bool {
            guard let command = WorkbenchKeyCommand.command(keyCode: event.keyCode,
                                                           modifiers: event.modifierFlags) else { return false }
            switch command {
            case .moveSelection(let direction):
                viewModel.selection.move(direction, in: viewModel.rowIds)
            case .extendSelection(let direction):
                viewModel.selection.extend(direction, in: viewModel.rowIds)
            case .selectAll:
                viewModel.selection.selectAll(viewModel.rowIds)
            case .newBookmark:
                viewModel.requestCreate(.bookmark)
            case .newGroup:
                viewModel.requestCreate(.directory)
            case .edit:
                // Editing only makes sense for a single row.
                guard let id = viewModel.selection.single else { return false }
                editingId = id
            case .delete:
                viewModel.requestDelete()
            case .open:
                viewModel.requestOpen()
            case .clearSelection:
                guard !viewModel.selection.isEmpty else { return false }
                viewModel.selection.clear()
            }
            return true
        }
    }
}



// MARK: - Table Header

fileprivate extension ManageView.Workbench {
    private struct Header: View {
        @Binding var width1: CGFloat
        @Binding var width2: CGFloat
        let min1: CGFloat
        let min2: CGFloat
        let total: CGFloat
        
        var body: some View {
            HStack(spacing: 0) {
                Text("Name")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.leading, Constant.leading1 + Constant.gap1 + Constant.iconWidth)
                    .frame(width: width1, alignment: .leading)
                
                ColumnWidthDragger(width: $width1, min: min1)
                
                Text("Description")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: width2, alignment: .leading)
                
                ColumnWidthDragger(width: $width2, min: min2)
                
                Text("Tags")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: total, height: 28)
            .background(Color(NSColor.windowBackgroundColor))
            .overlay(
                Rectangle()
                    .fill(Color.gray.opacity(0.2))
                    .frame(height: 1),
                alignment: .bottom
            )
        }
    }
}

// MARK: - Table Row with Drag and Drop

fileprivate extension ManageView.Workbench {
    struct Row: View {
        let index: Int
        let row: WorkbenchViewModel.Row
        @Binding var drag: WorkbenchViewModel.Row?
        @Binding var dragIds: [UUID]
        let isSelected: Bool
        let listActive: Bool
        /// Shared multi-selection menu data; nil unless several rows are selected.
        let menuSummary: WorkbenchViewModel.MenuSummary?
        @Binding var presentEditor: Bool
        let width1: CGFloat
        let width2: CGFloat
        let totalWidth: CGFloat
        let search: String
        let onDrop: (UUID, UUID, DragPosition) -> Void
        let cascade: (UUID, UUID) -> CascadeOrder
        let indentColor: (Int) -> Color
        @Binding var dragTarget: (Int, DragPosition, UUID)?
        let onUngroup: (UUID) -> Void
        let onToggle: (UUID) -> Void
        @State private var dragPosition: DragPosition? = nil
        private var hasIndicator: Bool { _propose(dragPosition)?.operation == .move }
        private var height: CGFloat { Constant.rowHeight }
        @EnvironmentObject private var dragSession: DragSession
        @State private var dragAnchor = DragAnchor()
        
        @State private var presentContextMenu = false
        @State private var presentUngroupAlert: Bool = false
        
        @EnvironmentObject var housekeeper: Housekeeper
        @EnvironmentObject var viewModel: WorkbenchViewModel
        
        /// Multi-row menu applies when this row is part of a multi-selection.
        private var multiMenu: WorkbenchViewModel.MenuSummary? { isSelected ? menuSummary : nil }
        
        var body: some View {
            HStack(spacing: 0) {
                // Name column
                IconAndNameCell(row: row, search: search, indentColor: indentColor, onToggle: onToggle)
                    .frame(width: width1, alignment: .leading)
                
                Spacer()
                    .frame(width: Constant.resizerWidth)
                
                // Description column
                CondensedText(text: row.description, search: search, color: .secondary)
                    .frame(width: width2, alignment: .leading)
                
                Spacer()
                    .frame(width: Constant.resizerWidth)
                
                // Tags column
                CondensedText(text: (row.tags ?? []).joined(separator: ", "), search: search, color: .secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: height)
            .frame(width: totalWidth, alignment: .leading)
            .background(backgroundColor)
            .overlay(
                // Outer border (white)
                Rectangle()
                    .strokeBorder(Color.clear, lineWidth: 1)
                    .opacity(presentContextMenu ? 1 : 0)
            )
            .overlay(
                // Inner border (red, inset)
                Rectangle()
                    .inset(by: 1) // 👈 match outer lineWidth
                    .strokeBorder(contextBorderColor2, lineWidth: 2)
                    .opacity(presentContextMenu ? 1 : 0)
            )
            .background(
                RightClickMonitorView {
                    // Finder: right-clicking outside the selection selects only that row first.
                    if !isSelected {
                        viewModel.selection.click(row.id)
                    }
                    presentContextMenu = true
                }
            )
            .help(row.extra ?? "")
            .popover(isPresented: $presentEditor) {
                SwiftUI.Group {
                    switch row.entryType {
                    case .bookmark:
                        BookmarkEditor(viewModel: BookmarkEditorViewModel(mode: .update(row.id),
                                                               housekeeper: housekeeper,
                                                               dominator: Dominator()))
                    case .directory:
                        GroupEditor(viewModel: GroupEditorViewModel(mode: .update(row.id), housekeeper: housekeeper))
                    }
                }
                .frame(width: 400)
            }
            .trackingDragAnchor(dragAnchor)
            .onDrag {
                drag = row
                if let multiMenu {
                    // Dragging part of a multi-selection drags the whole selection.
                    dragIds = viewModel.topmost(multiMenu.targets)
                } else {
                    // Finder: dragging an unselected row selects just that row.
                    if !isSelected { viewModel.selection.click(row.id) }
                    dragIds = [row.id]
                }
                return dragSession.begin(.workbench, primaryId: row.id, ids: dragIds)
            } preview: {
                CursorAnchoredDragPreview(anchor: dragAnchor) {
                    HStack(spacing: 8) {
                        if let multiMenu {
                            Image(systemName: "square.stack.3d.up.fill")
                                .font(.system(size: 14))
                            Text(viewModel.summary(multiMenu.targets).text)
                                .font(.system(size: 14))
                                .foregroundStyle(.primary)
                        } else {
                            ViewHelper.snapshotIcon(row.icon, side: 16)
                            Text(row.title)
                                .font(.system(size: 14))
                                .foregroundStyle(.primary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.accentColor)
                    .cornerRadius(6)
                    .shadow(color: .black.opacity(0.2), radius: 4, x: 0, y: 2)
                }
            }
            .onDrop(of: [.stashEntryRef], delegate: Dropper(
                id: row.id,
                drag: $drag,
                dragPosition: $dragPosition,
                rowHeight: height,
                expanded: row.expanded,
                onDrop: onDrop,
//                cascade: cascade,
                propose: _propose
            ))
            // One tap gesture reading the click count: stacking `onTapGesture(count: 2)` in front
            // of a single tap makes every click wait out the double-click interval.
            .onTapGesture {
                let event = NSApp.currentEvent
                let flags = event?.modifierFlags ?? NSEvent.modifierFlags
                if (event?.clickCount ?? 1) >= 2, !flags.contains(.command), !flags.contains(.shift) {
                    // Double-click acts on this row only.
                    viewModel.selection.click(row.id)
                    if row.expandable {
                        onToggle(row.id)
                    } else {
                        viewModel.open(row.id)
                    }
                } else if flags.contains(.command) {
                    viewModel.selection.commandClick(row.id)
                } else if flags.contains(.shift) {
                    viewModel.selection.shiftClick(row.id, in: viewModel.rowIds)
                } else {
                    viewModel.selection.click(row.id)
                }
            }
            .contextMenu {
                Text(row.title)
                if let extra = row.extra {
                    Text(extra)
                }
                Divider()
                if let menu = multiMenu {
                    let openable = menu.openable
                    let copyable = menu.copyable
                    if !openable.isEmpty {
                        Button("Open \(openable.count) Items") {
                            viewModel.requestOpen(openable)
                        }
                    }
                    if !copyable.isEmpty {
                        Button("Copy \(copyable.count) Links") {
                            viewModel.copy(copyable)
                        }
                    }
                    Divider()
                    Button("Delete \(menu.deleteCount) Items", role: .destructive) {
                        viewModel.requestDelete(menu.targets)
                    }
                    .keyboardShortcut(.delete, modifiers: .command)
                } else {
                    if row.actionable {
                        Button("Open") {
                            viewModel.open(row.id)
                        }
                    }
                    if row.copyable {
                        Button("Copy") {
                            viewModel.copy(row.id)
                        }
                    }
                    Button("Edit") {
                        viewModel.selection.click(row.id)
                        presentEditor = true
                    }
                    .keyboardShortcut("i", modifiers: .command)
                    Divider()
                    if row.entryType == .directory {
                        Button("Ungroup") {
                            presentUngroupAlert = true
                        }
                    }
                    Button("Delete", role: .destructive) {
                        viewModel.requestDelete([row.id])
                    }
                    .keyboardShortcut(.delete, modifiers: .command)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in
                presentContextMenu = false
            }
            .onChange(of: dragPosition) { _, newValue in
                if let position = newValue, hasIndicator {
                    dragTarget = (index, position, row.id)
                } else if row.id == dragTarget?.2 {
                    dragTarget = nil
                }
            }
            .alert("Sure to ungroup \"\(row.title)\" ?", isPresented: $presentUngroupAlert, actions: {
                Button("Confirm", role: .destructive) {
                    onUngroup(row.id)
                }
            }, message: {
                Text("All bookmarks and sub-groups will get dropped in place. This action cannot be undone.")
            })
        }
        
        private func _propose(_ position: DragPosition?) -> DropProposal? {
            // #53: Sidebar groups can't be dropped onto the Workbench.
            if dragSession.payload(from: .sidebar) != nil {
                return DropProposal(operation: .forbidden)
            }
            guard let position = position, let drag = drag else { return nil }

            // #49: hidden rows sit between visible ones, so no drop is predictable while filtered.
            if viewModel.filtering {
                return DropProposal(operation: .forbidden)
            }

            if dragIds.count > 1 {
                // Multi-row: refuse the whole drop if any dragged item would land on itself or in its own subtree.
                let valid = BlockMove.isValid(dragIds, anchor: row.id, position: position, in: viewModel.entries)
                return DropProposal(operation: valid ? .move : .forbidden)
            }
            
            switch cascade(row.id, drag.id) {
            case .none:
                if row.expandable {
                    return DropProposal(operation: .move)
                } else {
                    switch position {
                    case .before, .after:
                        return DropProposal(operation: .move)
                    case .in:
                        return DropProposal(operation: .forbidden)
                    }
                }
            case .up:
                return DropProposal(operation: .forbidden)
            case .down:
                switch(position) {
                case .before:
                    return DropProposal(operation: .move)
                case .in:
                    fallthrough
                case .after:
                    return DropProposal(operation: .forbidden)
                }
            }
        }
        
        private var backgroundColor: Color {
            if isSelected {
                if dragTarget != nil || !listActive {
                    return Color(nsColor: .unemphasizedSelectedContentBackgroundColor).opacity(0.8)
                }
                return Color(nsColor: .selectedContentBackgroundColor).opacity(0.8)
            }
            let colors = NSColor.alternatingContentBackgroundColors
            return Color(colors[index % colors.count])
        }
        
        private var contextBorderColor1: Color {
            if isSelected {
                return Color.clear
            }
            return Color.accentColor
        }
        
        private var contextBorderColor2: Color {
            if isSelected {
                return Color.white
            }
            return Color.accentColor
        }
    }
}

fileprivate extension ManageView.Workbench {
    private struct IconAndNameCell: View {
        let row: WorkbenchViewModel.Row
        let search: String
        let indentColor: (Int) -> Color
        let onToggle: (UUID) -> Void

        var body: some View {
            HStack(spacing: 0) {
                ForEach(0..<row.trail.count, id: \.self) { index in
                    Rectangle()
                        .frame(width: 1)
                        .frame(width: Constant.indentWidth)
                        .frame(maxHeight: .infinity)
                        .foregroundColor(indentColor(index))
                }
                HStack(spacing: Constant.gap1) {
                    ViewHelper.icon(row.icon, side: Constant.iconWidth)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard row.expandable else { return }
                            onToggle(row.id)
                        }
                    CondensedText(text: row.title, search: search, color: .primary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, Constant.leading1)
        }
    }
}

fileprivate extension ManageView.Workbench {
    /// While searching, shows the longest condensation of the text (matches kept, the rest
    /// elided with "...") that fits the column, re-chosen whenever the column width changes.
    /// Without a search it's the plain text, tail-truncated to the column.
    private struct CondensedText: View {
        let text: String
        let search: String
        let color: Color

        var body: some View {
            let candidates = text.condensations(matching: search)
            ViewThatFits(in: .horizontal) {
                ForEach(candidates.indices, id: \.self) { index in
                    _text(candidates[index])
                }
            }
        }

        private func _text(_ string: String) -> some View {
            Text(string.emphasize(search) { attr in
                attr.foregroundColor = color
                attr.font = .system(size: 14, weight: .medium)
            } highlightStyle: { attr, range in
                attr[range].foregroundColor = .theme
                attr[range].font = .system(size: 14, weight: .bold)
            })
            .lineLimit(1)
            .truncationMode(.tail)
        }
    }
}

// MARK: - Column Resizer

fileprivate extension ManageView.Workbench {
    private struct ColumnWidthDragger: View {
        @Binding var width: CGFloat
        let min: CGFloat
        
        @State private var startWidth: CGFloat?
        @State private var startX: CGFloat?
        @State private var hovering = false
        
        var body: some View {
            Rectangle()
                .fill(Color.gray.opacity(0.35))
                .frame(width: 1)
                .frame(width: Constant.resizerWidth)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
                .onHover { hovering in
                    self.hovering = hovering
                    if hovering {
                        NSCursor.resizeLeftRight.set()
                    } else {
                        NSCursor.arrow.set()
                    }
                }
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { value in
                            if startWidth == nil {
                                startWidth = width
                                startX = value.startLocation.x
                            }
                            let delta = value.location.x - (startX ?? value.startLocation.x)
                            let proposed = (startWidth ?? width) + delta
                            width = max(min, proposed)
                        }
                        .onEnded { _ in
                            startWidth = nil
                            startX = nil
                        }
                )
        }
    }
}

fileprivate extension ManageView.Workbench {
    enum Constant {
        static let rowHeight: CGFloat = 36
        static let resizerWidth: CGFloat = 12
        static let initialWidth1: CGFloat = 280
        static let initialWidth2: CGFloat = 260
        static let initialWidth3: CGFloat = 120
        static let minWidth1: CGFloat = 180
        static let minWidth2: CGFloat = 120
        
        static let leading1: CGFloat = 24
        static let gap1: CGFloat = 12
        static let iconWidth: CGFloat = 16
        
        static let dragIndicatorHeight: CGFloat = 2
        static let dragIndicatorDot: CGFloat = 7
        /// Width of one nesting level in the Name column.
        static let indentWidth: CGFloat = 12
        
        static let cornerRadius: CGFloat = 2
    }
}
