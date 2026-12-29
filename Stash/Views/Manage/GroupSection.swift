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
        @State private var drag: SidebarViewModel.Row?
        
        // macOS 26 SwiftUI List reuse bug:
        // Row @State leaks after drag reorder.
        // Remove _version hack once fixed.
        @State private var _version = 0
        
        @State private var dragTarget: UUID?
        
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
        @Binding var drag: SidebarViewModel.Row?
        @Binding var dragTarget: UUID?
        let onToggleExpansion: () -> Void
        let onTap: () -> Void
        let onDrop: (UUID, UUID, DragPosition) -> Void
        /// A Workbench drag dropped into this group (#53). The "All Bookmarks" root row has none yet (#57).
        var onDropInto: ([UUID]) -> Void = { _ in }
        let onDelete: (UUID) -> Void
        let onUngroup: (UUID) -> Void
        let cascade: (UUID, UUID) -> CascadeOrder
        private var height: CGFloat { Constant.rowHeight }
        
        @State private var dragPosition: DragPosition? = nil
        private var hasIndicator: Bool {
            if let ids = _workbenchDragIds {
                return dragPosition == .in && viewModel.canMove(ids, into: row.id)
            }
            return _propose(dragPosition)?.operation == .move
        }
        /// Ids of a Workbench drag in flight, if any (#53).
        private var _workbenchDragIds: [UUID]? { dragSession.payload(from: .workbench)?.ids }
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
                        _indicator2(childCount: viewModel.strideCount(row.id))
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
            .onDrag {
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
            }
            .onDrop(of: [.stashEntryRef], delegate: SidebarDropper(
                session: dragSession,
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
                    dragPosition: $dragPosition,
                    isValid: { viewModel.canMove($0, into: row.id) },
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
            let dragging = _workbenchDragIds != nil || (drag != nil && drag?.id != row.id)
            guard position == .in,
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

/// Routes a Sidebar row's drop events: Workbench drags go "into" the group (#53),
/// everything else keeps the Sidebar's own before/in/after reorder.
private struct SidebarDropper: DropDelegate {
    let session: DragSession
    let reorder: Dropper<SidebarViewModel.Row>
    let into: IntoDropper

    private var fromWorkbench: Bool { session.payload(from: .workbench) != nil }

    func dropEntered(info: DropInfo) {
        fromWorkbench ? into.dropEntered(info: info) : reorder.dropEntered(info: info)
    }

    func dropExited(info: DropInfo) {
        fromWorkbench ? into.dropExited(info: info) : reorder.dropExited(info: info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        fromWorkbench ? into.dropUpdated(info: info) : reorder.dropUpdated(info: info)
    }

    func performDrop(info: DropInfo) -> Bool {
        fromWorkbench ? into.performDrop(info: info) : reorder.performDrop(info: info)
    }
}
