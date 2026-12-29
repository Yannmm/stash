//
//  BlockMove.swift
//  Stash
//

import Foundation

/// Moves several entries as one contiguous block relative to an anchor entry (multi-row drag & drop).
///
/// - Selected descendants of a moved group are dropped: they travel inside the group.
/// - The block keeps the given order and every entry in it gets the same new parent.
/// - The whole move is refused if any entry would land on itself or inside its own subtree.
enum BlockMove {
    enum Outcome {
        /// Not allowed; nothing should change.
        case refused
        /// Allowed, but parents and sibling order would stay the same; skip the write.
        case unchanged
        case moved([any Entry])
    }

    /// Whether `ids` may be dropped at `position` relative to `anchorId`.
    static func isValid(_ ids: [UUID], anchor anchorId: UUID, position: DragPosition, in entries: [any Entry]) -> Bool {
        _isValid(ids, anchor: anchorId, position: position, byId: _index(entries))
    }

    /// - Parameter ids: entries to move, in visual order.
    static func apply(_ ids: [UUID], anchor anchorId: UUID, position: DragPosition, in entries: [any Entry]) -> Outcome {
        let byId = _index(entries)
        let top = _topmost(ids, byId: byId)

        guard _isValid(top, anchor: anchorId, position: position, byId: byId),
              let anchor = byId[anchorId] else {
            return .refused
        }

        let newParent = position == .in ? anchorId : anchor.parentId
        let block: [any Entry] = top.compactMap {
            guard var entry = byId[$0] else { return nil }
            entry.parentId = newParent
            return entry
        }

        let moving = Set(top)
        var result = entries.filter { !moving.contains($0.id) }
        guard var index = result.firstIndex(where: { $0.id == anchorId }) else { return .refused }
        switch position {
        case .before: break
        // `.in` puts the block first among the group's children.
        case .after, .in: index += 1
        }
        result.insert(contentsOf: block, at: index)

        return _layout(result) == _layout(entries) ? .unchanged : .moved(result)
    }

    /// Whether `ids` may be moved into `groupId` (`nil` = top level): refused if nothing would move
    /// (all already direct children) or if a dragged group would land in its own subtree.
    static func isValidInto(_ ids: [UUID], group groupId: UUID?, in entries: [any Entry]) -> Bool {
        _incoming(ids, group: groupId, byId: _index(entries)) != nil
    }

    /// Moves `ids` into `groupId`, or to the top level when `groupId` is nil (Sidebar drop, #53 / #57).
    ///
    /// Entries not yet direct children of the target become its first children, in the given order.
    /// - Parameter ids: entries to move, in visual order.
    static func applyInto(_ ids: [UUID], group groupId: UUID?, in entries: [any Entry]) -> Outcome {
        let byId = _index(entries)
        guard let incoming = _incoming(ids, group: groupId, byId: byId) else { return .refused }
        let block: [any Entry] = incoming.compactMap {
            guard var entry = byId[$0] else { return nil }
            entry.parentId = groupId
            return entry
        }
        let moving = Set(incoming)
        var result = entries.filter { !moving.contains($0.id) }
        let index: Int
        if let groupId {
            guard let groupIndex = result.firstIndex(where: { $0.id == groupId }) else { return .refused }
            index = groupIndex + 1
        } else {
            index = 0
        }
        result.insert(contentsOf: block, at: index)
        return .moved(result)
    }

    // MARK: - Private

    private static func _index(_ entries: [any Entry]) -> [UUID: any Entry] {
        var byId = [UUID: any Entry]()
        for entry in entries { byId[entry.id] = entry }
        return byId
    }

    /// Topmost `ids` that are not yet direct children of `groupId` (`nil` = top level), or nil if the move is refused.
    private static func _incoming(_ ids: [UUID], group groupId: UUID?, byId: [UUID: any Entry]) -> [UUID]? {
        let top = _topmost(ids, byId: byId)
        if let groupId {
            guard _isValid(top, anchor: groupId, position: .in, byId: byId) else { return nil }
        } else {
            // The top level is always a container and sits inside no subtree.
            guard top.allSatisfy({ byId[$0] != nil }) else { return nil }
        }
        let incoming = top.filter { byId[$0]?.parentId != groupId }
        return incoming.isEmpty ? nil : incoming
    }

    /// Dedups `ids` and drops those whose ancestor is also listed, keeping the given order.
    private static func _topmost(_ ids: [UUID], byId: [UUID: any Entry]) -> [UUID] {
        var seen = Set<UUID>()
        let unique = ids.filter { seen.insert($0).inserted }
        return WorkbenchSelection.topmost(unique) { byId[$0]?.parentId }
    }

    private static func _isValid(_ ids: [UUID], anchor anchorId: UUID, position: DragPosition, byId: [UUID: any Entry]) -> Bool {
        guard !ids.isEmpty,
              let anchor = byId[anchorId],
              ids.allSatisfy({ byId[$0] != nil }) else {
            return false
        }
        if position == .in, !anchor.container { return false }

        // The anchor must not be a moved entry, nor sit inside a moved entry's subtree.
        let moving = Set(ids)
        var current: UUID? = anchorId
        var visited = Set<UUID>()
        while let id = current, visited.insert(id).inserted {
            if moving.contains(id) { return false }
            current = byId[id]?.parentId
        }
        return true
    }

    /// Sibling order per parent. Two lists with the same layout show the same tree, even if the flat order differs.
    private static func _layout(_ entries: [any Entry]) -> [UUID?: [UUID]] {
        var layout = [UUID?: [UUID]]()
        for entry in entries { layout[entry.parentId, default: []].append(entry.id) }
        return layout
    }
}
