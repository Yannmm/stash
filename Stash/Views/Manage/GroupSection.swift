//
//  GroupSection.swift
//  Stash
//
//  Created by Rayman on 2025/12/25.
//

import SwiftUI
import UniformTypeIdentifiers

extension ManageView.Sidebar {
    struct GroupSection: View {
        @EnvironmentObject var viewModel: SidebarViewModel
        @EnvironmentObject private var dragSession: DragSession
        let proxy: ScrollViewProxy
        @Binding var dragTarget: UUID?
        /// Bumped after every drop; see `Sidebar._version`.
        @Binding var _version: Int
        @State private var drag: SidebarViewModel.Row?
        
        var body: some View {
            if viewModel.rows.count > 0 {
                Section {
                    ForEach(viewModel.rows, id: \.id) { row in
                        Row(
                            row: row,
                            icon: nil,
                            drag: $drag,
                            dragTarget: $dragTarget,
                            onToggleExpansion: {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    viewModel.toggleExpansion(row.id)
                                }
                            },
                            onTap: {
                                viewModel.wrapper.selection = row.id
                            },
                            onDrop: { id, subjectId, position in
                                dragSession.end()
                                viewModel.move(subjectId, relativeTo: id, position: position)
                                _version += 1
                                dragTarget = nil
                            },
                            onDropInto: { ids in
                                viewModel.move(ids, into: row.id)
                                _version += 1
                                dragTarget = nil
                            },
                            onDelete: { id in
                                viewModel.delete(id)
                            },
                            onUngroup: { id in
                                viewModel.ungroup(id)
                            },
                            cascade: { id, subjectId in
                                viewModel.cascade(from: subjectId, to: id)
                            }
                        )
                        .id("\(row.id)-\(_version)")
                    }
                } header: {
                    SectionHeader(title: "Groups")
                }
                .onReceive(viewModel.wrapper.$reveal.compactMap({ $0 })) { id in
                    // Wait for ancestor expansion to land in `rows` and lay out before scrolling.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            proxy.scrollTo("\(id)-\(_version)", anchor: .center)
                        }
                        viewModel.wrapper.reveal = nil
                    }
                }
            }
        }
    }
}

extension ManageView.Sidebar.GroupSection {
    struct Row: View {
        let row: SidebarViewModel.Row
        let icon: String?
        /// The "All Bookmarks" row: drops move entries to the top level (#57); it can't be dragged.
        var isRoot = false
        @Binding var drag: SidebarViewModel.Row?
        @Binding var dragTarget: UUID?
        let onToggleExpansion: () -> Void
        let onTap: () -> Void
        let onDrop: (UUID, UUID, DragPosition) -> Void
        /// An "into" drop: a Workbench drag into this group (#53), or any drag onto "All Bookmarks" (#57).
        var onDropInto: ([UUID]) -> Void = { _ in }
        let onDelete: (UUID) -> Void
        let onUngroup: (UUID) -> Void
        let cascade: (UUID, UUID) -> CascadeOrder
        private var height: CGFloat { Constant.rowHeight }
        
        @State private var dragPosition: DragPosition? = nil
        private var hasIndicator: Bool {
            if let ids = _intoDragIds {
                return dragPosition == .in && viewModel.canMove(ids, into: _intoTarget)
            }
            return _propose(dragPosition)?.operation == .move
        }
        /// Where an "into" drop on this row moves entries: the group, or the top level for "All Bookmarks".
        private var _intoTarget: UUID? { isRoot ? nil : row.id }
        /// Drag sources handled as "into" drops: only the Workbench on group rows (#53), both on "All Bookmarks" (#57).
        private var _intoSources: Set<DragSession.Source> { isRoot ? [.workbench, .sidebar] : [.workbench] }
        /// Ids of an in-flight drag this row handles as "into", if any.
        private var _intoDragIds: [UUID]? {
            dragSession.current.flatMap { _intoSources.contains($0.source) ? $0.ids : nil }
        }
        @State private var expandTask: Task<Void, Never>? = nil
        @State private var dragAnchor = DragAnchor()
        
        @State private var presentEditor = false
        @State private var presentDeletionAlert = false
        @State private var presentUngroupAlert = false
        @State private var presentContextMenu = false
        
        @EnvironmentObject var viewModel: SidebarViewModel
        @EnvironmentObject private var dragSession: DragSession
        
        var body: some View {
            HStack(alignment: .center, spacing: 0) {
                _leadingGap(row.level)
                Image(systemName: image)
                    .font(.system(size: 16))
                    .frame(width: 16, height: 16, alignment: .center)
                    .foregroundStyle(imageColor)
                    .onTapGesture {
                        guard row.groupCount > 0 else { return }
                        onToggleExpansion()
                    }
                Spacer()
                    .frame(width: 6)
                Text(row.name)
                    .font(.system(size: 14))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(.primary)
                Spacer()
                Text(row.groupCount > 0 ? "\(row.bookmarkCount)/\(row.groupCount)" : "\(row.bookmarkCount)")
                    .font(.system(size: 13))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, Constant.horizontalPadding)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .frame(height: height)
            .background(
                RoundedRectangle(cornerRadius: Constant.cornerRadius)
                    .fill(backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Constant.cornerRadius)
                    .strokeBorder(contextBorderColor, lineWidth: 2)
                    .opacity(presentContextMenu ? 1 : 0)
            )
            .background(
                RightClickMonitorView {
                    presentContextMenu = true
                }
            )
            .overlay(alignment: .top) {
                if hasIndicator {
                    switch dragPosition! {
                    case .before:
                        _indicator1()
                            .offset(y: -(Constant.dragIndicatorDot * 0.5))
                    case .in:
                        // "All Bookmarks" highlights only itself, not the Groups section below.
                        _indicator2(childCount: isRoot ? 0 : viewModel.strideCount(row.id))
                    case .after:
                        _indicator1()
                            .offset(y: height - Constant.dragIndicatorDot * 0.5)
                    }
                }
            }
            .zIndex(hasIndicator ? 1 : 0)
            .onTapGesture(count: 2) {
                guard row.groupCount > 0 else { return }
                onToggleExpansion()
            }
            .onTapGesture {
                onTap()
            }
            .trackingDragAnchor(dragAnchor)
            .if(!isRoot) { $0.onDrag {
                drag = row
                return dragSession.begin(.sidebar, primaryId: row.id, ids: [row.id])
            } preview: {
                CursorAnchoredDragPreview(anchor: dragAnchor) {
                    HStack(spacing: 8) {
                        // TODO: reuse Image
                        Image(systemName: image)
                            .font(.system(size: 16))
                            .frame(width: 16, height: 16, alignment: .center)
                            .foregroundStyle(imageColor)
                        Text(row.name)
                            .font(.system(size: 14))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(NSColor.controlBackgroundColor).opacity(0.95))
                    .cornerRadius(6)
                    .shadow(color: .black.opacity(0.2), radius: 4, x: 0, y: 2)
                }
            } }
            .onDrop(of: [.stashEntryRef], delegate: SidebarDropper(
                session: dragSession,
                intoSources: _intoSources,
                reorder: Dropper(
                    id: row.id,
                    drag: $drag,
                    dragPosition: $dragPosition,
                    rowHeight: height,
                    expanded: row.expanded,
                    onDrop: onDrop,
                    propose: _propose
                ),
                into: IntoDropper(
                    session: dragSession,
                    sources: _intoSources,
                    dragPosition: $dragPosition,
                    isValid: { viewModel.canMove($0, into: _intoTarget) },
                    onDrop: onDropInto
                )
            ))
            .onChange(of: dragPosition) { oldValue, newValue in
                handleDragPositionChange(newValue)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in
                presentContextMenu = false
            }
            .contextMenu {
                // Root "All Bookmarks" pseudo-row (icon != nil) has no menu.
                if icon == nil {
                    Text(row.name)
                    Divider()
                    Button("Edit") {
                        presentEditor = true
                    }
                    Divider()
                    Button("Ungroup") {
                        presentUngroupAlert = true
                    }
                    Button("Delete", role: .destructive) {
                        presentDeletionAlert = true
                    }
                }
            }
            .popover(isPresented: $presentEditor) {
                GroupEditor(viewModel: GroupEditorViewModel(mode: .update(row.id), housekeeper: viewModel.housekeeper))
                    .frame(width: 400)
            }
            .alert("Sure to delete \"\(row.name)\" ?", isPresented: $presentDeletionAlert, actions: {
                Button("Remove", role: .destructive) {
                    onDelete(row.id)
                }
            }, message: {
                Text("All bookmarks and sub-groups will also get deleted. This action cannot be undone.")
            })
            .alert("Sure to ungroup \"\(row.name)\" ?", isPresented: $presentUngroupAlert, actions: {
                Button("Confirm", role: .destructive) {
                    onUngroup(row.id)
                }
            }, message: {
                Text("All bookmarks and sub-groups will get dropped in place. This action cannot be undone.")
            })
        }
        
        private var image: String {
            icon ?? (row.expanded ? "cube.box" : (row.groupCount > 0 ? "cube.box.fill" : "cube.box"))
        }
        
        private var imageColor: Color {
            if icon != nil {
                return .secondary
            } else {
                if row.expanded || row.groupCount > 0 {
                    return Color.theme
                } else {
                    return .secondary
                }
            }
        }
        
        /// Handles auto-expand when hovering over an expandable item during drag
        private func handleDragPositionChange(_ position: DragPosition?) {
            if let p = position, hasIndicator {
                dragTarget = row.id
            } else if row.id == dragTarget {
                dragTarget = nil
            }
            // TODO: maybe need to change?
            
            expandTask?.cancel()
            expandTask = nil
            guard !row.expanded else { return }
            
            // Only start expand timer if:
            // 1. Position is .in (hovering over middle zone)
            // 2. The row has children (groupCount > 0)
            // 3. The row is not already expanded
            // 4. We're actually dragging something (not self)
            let dragging = _intoDragIds != nil || (drag != nil && drag?.id != row.id)
            guard !isRoot,
                  position == .in,
                  row.groupCount > 0,
                  dragging else {
                return
            }
            
            let delay: UInt64 = 1_000_000_000 // 0.7 seconds in nanoseconds
            
            // Start a delayed task to expand
            expandTask = Task {
                do {
                    try await Task.sleep(nanoseconds: delay)
                    // Check if still valid after delay
                    if !Task.isCancelled {
                        await MainActor.run {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                onToggleExpansion()
                            }
                        }
                    }
                } catch {
                    // Task was cancelled, do nothing
                }
            }
        }
        
        private func _propose(_ position: DragPosition?) -> DropProposal? {
            guard let position = position, let drag = drag else { return nil }
            
            switch cascade(row.id, drag.id) {
            case .none:
                return DropProposal(operation: .move)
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
            if row.selected {
                if dragTarget != nil {
                    return Color(nsColor: .unemphasizedSelectedContentBackgroundColor).opacity(0.8)
                }
                return Color(nsColor: .selectedContentBackgroundColor).opacity(0.8)
            }
            return Color.clear
        }
        
        private var contextBorderColor: Color {
            row.selected ? Color.white : Color.accentColor
        }
        
        /// Before/after line, indented to the row's depth: "after the group's last child" and
        /// "before the group's next sibling" share a y, the indent tells them apart.
        private func _indicator1() -> some View {
            HStack(spacing: 0) {
                Circle()
                    .strokeBorder(Color.accentColor, lineWidth: Constant.dragIndicatorHeight)
                    .frame(width: Constant.dragIndicatorDot, height: Constant.dragIndicatorDot)
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(height: Constant.dragIndicatorHeight)
            }
            .padding(.leading, Constant.horizontalPadding + CGFloat(row.level) * Constant.leadingGap)
            .allowsHitTesting(false)
        }
        
        private func _indicator2(childCount: Int) -> some View {
            RoundedRectangle(cornerRadius: Constant.cornerRadius)
                .fill(Color.accentColor.opacity(0.3))
                .frame(height: (Double(childCount) + 1) * height)
                .allowsHitTesting(false)
        }
        
        private func _leadingGap(_ count: Int) -> some View {
            ForEach(0..<count, id: \.self) { _ in
                Spacer().frame(width: Constant.leadingGap)
            }
        }
        
        enum Constant {
            static let rowHeight: CGFloat = 36
            static let dragIndicatorHeight: CGFloat = 2
            static let dragIndicatorDot: CGFloat = 7
            static let horizontalPadding: CGFloat = 12
            static let cornerRadius: CGFloat = 6
            static let leadingGap: CGFloat = 16
        }
    }
}

/// Routes a Sidebar row's drop events: drags from `intoSources` go "into" the row (#53, #57),
/// everything else keeps the Sidebar's own before/in/after reorder.
private struct SidebarDropper: DropDelegate {
    let session: DragSession
    let intoSources: Set<DragSession.Source>
    let reorder: Dropper<SidebarViewModel.Row>
    let into: IntoDropper

    private var isInto: Bool { session.current.map { intoSources.contains($0.source) } ?? false }

    func dropEntered(info: DropInfo) {
        isInto ? into.dropEntered(info: info) : reorder.dropEntered(info: info)
    }

    func dropExited(info: DropInfo) {
        isInto ? into.dropExited(info: info) : reorder.dropExited(info: info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        isInto ? into.dropUpdated(info: info) : reorder.dropUpdated(info: info)
    }

    func performDrop(info: DropInfo) -> Bool {
        isInto ? into.performDrop(info: info) : reorder.performDrop(info: info)
    }
}
