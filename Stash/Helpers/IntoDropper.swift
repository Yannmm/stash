//
//  IntoDropper.swift
//  Stash
//

import SwiftUI
import UniformTypeIdentifiers

/// Drop delegate for an "into" drop on a Sidebar row: a Workbench drag onto a group (#53),
/// or a Workbench or Sidebar drag onto "All Bookmarks" (#57).
///
/// Only "into" is offered, wherever the cursor is on the row. The move runs only if the dropped
/// provider carries the current session's primary id.
struct IntoDropper: DropDelegate {
    let session: DragSession
    /// Drag sources this row accepts.
    var sources: Set<DragSession.Source> = [.workbench]
    @Binding var dragPosition: DragPosition?
    /// Whether the session's ids may move into this row's group.
    let isValid: ([UUID]) -> Bool
    let onDrop: ([UUID]) -> Void

    private var payload: DragSession.Payload? {
        session.current.flatMap { sources.contains($0.source) ? $0 : nil }
    }

    func dropEntered(info: DropInfo) {
        dragPosition = .in
    }

    func dropExited(info: DropInfo) {
        dragPosition = nil
        NSCursor.arrow.set()
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        dragPosition = .in
        guard let payload, isValid(payload.ids) else {
            NSCursor.operationNotAllowed.set()
            return DropProposal(operation: .forbidden)
        }
        NSCursor.arrow.set()
        return DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragPosition = nil
        guard let payload, isValid(payload.ids),
              let provider = info.itemProviders(for: [.stashEntryRef]).first else {
            return false
        }
        let session = session
        let onDrop = onDrop
        _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.stashEntryRef.identifier) { data, _ in
            DispatchQueue.main.async {
                guard session.matches(data), session.current == payload else { return }
                session.end()
                onDrop(payload.ids)
            }
        }
        return true
    }
}
