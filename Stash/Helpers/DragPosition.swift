//
//  DragPosition.swift
//  Stash
//
//  Created by Rayman on 2026/2/9.
//

import SwiftUI
import UniformTypeIdentifiers

enum DragPosition {
    case `in`
    case before
    case after
}

struct Dropper<T: Identifiable>: DropDelegate {
    let id: T.ID
    @Binding var drag: T?
    @Binding var dragPosition: DragPosition?
    let rowHeight: CGFloat
    let expanded: Bool
    let onDrop: (T.ID, T.ID, DragPosition) -> Void
    let propose: (DragPosition?) -> DropProposal?
    
    // Only before/after zones - middle zone is rejected
    private var threshold: CGFloat { rowHeight / 3 }

    func performDrop(info: DropInfo) -> Bool {
        defer { drag = nil }
        
        guard let drag = drag,
              drag.id != id,
              let position = dragPosition else {
            reset()
            return false
        }
        
        onDrop(id, drag.id, position)
        reset()
        return true
    }
    
    func dropEntered(info: DropInfo) {
        guard drag?.id != id else { return }
        _updatePosition(info)
    }
    
    func dropExited(info: DropInfo) {
        reset()
        NSCursor.arrow.set()
    }
    
    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard drag?.id != id else {
            NSCursor.operationNotAllowed.set()
            return DropProposal(operation: .forbidden)
        }
        
        _updatePosition(info)
        let proposal = propose(dragPosition)
        if proposal?.operation == .forbidden {
            NSCursor.operationNotAllowed.set()
        } else {
            NSCursor.arrow.set()
        }
        return proposal
    }
    
    private func reset() {
        dragPosition = nil
    }
    
    
    private func _updatePosition(_ info: DropInfo) {
        guard let drag = drag else { return }

        let location = info.location
        
        if location.y < threshold {
            dragPosition = .before
        } else if location.y > (rowHeight - threshold) {
            if expanded {
                dragPosition = .in
            } else {
                dragPosition = .after
            }
        } else {
            dragPosition = .in
        }
    }
}

/// Drop delegate for a Workbench drag landing on a Sidebar group row (#53).
///
/// Only "into" is offered, wherever the cursor is on the row. The move runs only if the dropped
/// provider carries the current session's primary id, so a stale session (cancelled drag) or
/// content from another app never triggers a move.
struct IntoDropper: DropDelegate {
    let session: DragSession
    @Binding var dragPosition: DragPosition?
    /// Whether the session's ids may move into this row's group.
    let isValid: ([UUID]) -> Bool
    let onDrop: ([UUID]) -> Void

    private var payload: DragSession.Payload? {
        guard let current = session.current, current.source == .workbench else { return nil }
        return current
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
              let provider = info.itemProviders(for: [.plainText]).first else {
            return false
        }
        let session = session
        let onDrop = onDrop
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            let text = (object as? NSString) as String?
            DispatchQueue.main.async {
                guard session.matches(text), session.current == payload else { return }
                session.end()
                onDrop(payload.ids)
            }
        }
        return true
    }
}
