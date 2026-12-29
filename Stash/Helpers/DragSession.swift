//
//  DragSession.swift
//  Stash
//

import Foundation

/// The in-app drag currently in flight, shared by the Sidebar and the Workbench so a drop
/// in one view can understand a drag that started in the other (#53).
///
/// SwiftUI has no "drag ended" callback, so a cancelled drag leaves a stale session behind.
/// Each `onDrag` replaces it, and drop handlers only trust it when the dropped provider
/// carries the session's `primaryId` (see `matches`).
final class DragSession: ObservableObject {
    enum Source {
        case workbench
        case sidebar
    }

    struct Payload: Equatable {
        let source: Source
        /// The row the drag started on; its id is what the `NSItemProvider` carries.
        let primaryId: UUID
        /// Entries being dragged, topmost only, in visual order.
        let ids: [UUID]
    }

    @Published private(set) var current: Payload?

    func begin(_ source: Source, primaryId: UUID, ids: [UUID]) -> NSItemProvider {
        current = Payload(source: source, primaryId: primaryId, ids: ids)
        return NSItemProvider(object: primaryId.uuidString as NSString)
    }

    /// The current session if it started in `source`.
    func payload(from source: Source) -> Payload? {
        current?.source == source ? current : nil
    }

    func end() {
        current = nil
    }

    /// Whether `text` (the dropped provider's plain-text payload) belongs to the current session.
    func matches(_ text: String?) -> Bool {
        guard let current, let text, let id = UUID(uuidString: text) else { return false }
        return id == current.primaryId
    }
}
