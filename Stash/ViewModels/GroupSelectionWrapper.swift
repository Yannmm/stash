//
//  GroupSelectionWrapper.swift
//  Stash
//
//  Created by Yan Meng on 2026/3/20.
//

import Foundation

class GroupSelectionWrapper: ObservableObject {
    @Published var selection: UUID?
    /// A search text handed over from outside the manage view (e.g. the search panel).
    /// Consumed by `WorkbenchViewModel`, which resets it to nil.
    @Published var pendingSearch: PendingSearch?
    /// A group the sidebar should scroll to. Consumed (reset to nil) by the sidebar.
    @Published var reveal: UUID?
}

extension GroupSelectionWrapper {
    struct PendingSearch {
        let text: String
        /// Group to scope the search to; nil means all entries.
        let groupId: UUID?
    }
}
