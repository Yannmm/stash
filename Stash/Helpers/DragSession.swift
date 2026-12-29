//
//  DragSession.swift
//  Stash
//

import Foundation
import UniformTypeIdentifiers

extension UTType {
    /// Private drag type for in-app entry drags (#53). Only Stash's own drags carry it,
    /// so drops from other apps never reach the Sidebar or Workbench drop handlers.
    static let stashEntryRef = UTType(exportedAs: "com.rendezvousauoaradis.stash.entry-ref")
}

/// The in-app drag currently in flight, shared by the Sidebar and the Workbench so a drop
/// in one view can understand a drag that started in the other (#53).
///
/// SwiftUI has no "drag ended" callback, so a cancelled drag leaves a stale session behind.
/// That is harmless: drop targets accept only `UTType.stashEntryRef`, so the only drags they
/// see are Stash's own, and each of those starts with `begin`, replacing the session.
/// `performDrop` also checks that the dropped provider carries the session's `primaryId`.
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
        let provider = NSItemProvider()
        let data = Data(primaryId.uuidString.utf8)
        provider.registerDataRepresentation(forTypeIdentifier: UTType.stashEntryRef.identifier,
                                            visibility: .ownProcess) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    /// The current session if it started in `source`.
    func payload(from source: Source) -> Payload? {
        payload(from: [source])
    }

    /// The current session if it started in any of `sources`.
    func payload(from sources: Set<Source>) -> Payload? {
        current.flatMap { sources.contains($0.source) ? $0 : nil }
    }

    func end() {
        current = nil
    }

    /// Whether `data` (the dropped provider's `stashEntryRef` payload) belongs to the current session.
    func matches(_ data: Data?) -> Bool {
        guard let current, let data,
              let id = UUID(uuidString: String(decoding: data, as: UTF8.self)) else { return false }
        return id == current.primaryId
    }
}
