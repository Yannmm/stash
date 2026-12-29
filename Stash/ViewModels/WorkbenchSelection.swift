//
//  WorkbenchSelection.swift
//  Stash
//

import Foundation

/// Finder-style multi-selection over an ordered list of row ids.
///
/// - `selected`: every selected row.
/// - `anchor`: fixed end of a ⇧-range (set by plain click / ⌘-click / plain arrows).
/// - `cursor`: moving end; the row that gets keyboard focus and is scrolled into view.
struct WorkbenchSelection: Equatable {
    private(set) var selected: Set<UUID> = []
    private(set) var anchor: UUID?
    private(set) var cursor: UUID?

    var isEmpty: Bool { selected.isEmpty }
    var count: Int { selected.count }

    func contains(_ id: UUID) -> Bool { selected.contains(id) }

    /// The single selected id, if exactly one row is selected.
    var single: UUID? { selected.count == 1 ? selected.first : nil }

    /// Selected ids in visible order.
    func ordered(in rows: [UUID]) -> [UUID] {
        rows.filter { selected.contains($0) }
    }

    // MARK: - Mouse

    /// Plain click: select only that row.
    mutating func click(_ id: UUID) {
        selected = [id]
        anchor = id
        cursor = id
    }

    /// ⌘-click: toggle that row.
    mutating func commandClick(_ id: UUID) {
        if selected.contains(id) {
            selected.remove(id)
            if cursor == id { cursor = nil }
            if anchor == id { anchor = cursor }
        } else {
            selected.insert(id)
            anchor = id
            cursor = id
        }
    }

    /// ⇧-click: select range from anchor to that row.
    mutating func shiftClick(_ id: UUID, in rows: [UUID]) {
        guard let anchor, let range = _range(anchor, id, in: rows) else {
            click(id)
            return
        }
        selected = Set(rows[range])
        cursor = id
    }

    // MARK: - Keyboard

    enum Direction { case up, down }

    /// ↑/↓: collapse to one row and move. Wraps around (matches previous Workbench behavior).
    mutating func move(_ direction: Direction, in rows: [UUID]) {
        guard !rows.isEmpty else { return }
        let next: Int
        if let cursor, let i = rows.firstIndex(of: cursor) {
            switch direction {
            case .down: next = (i + 1) % rows.count
            case .up: next = (i - 1 + rows.count) % rows.count
            }
        } else {
            next = direction == .down ? 0 : rows.count - 1
        }
        click(rows[next])
    }

    /// ⇧↑/⇧↓: extend/shrink from the anchor. Does not wrap.
    mutating func extend(_ direction: Direction, in rows: [UUID]) {
        guard let anchor, let cursor, let c = rows.firstIndex(of: cursor), rows.contains(anchor) else {
            move(direction, in: rows)
            return
        }
        let next: Int
        switch direction {
        case .down: next = min(c + 1, rows.count - 1)
        case .up: next = max(c - 1, 0)
        }
        shiftClick(rows[next], in: rows)
    }

    /// ⌘A
    mutating func selectAll(_ rows: [UUID]) {
        guard !rows.isEmpty else { return }
        selected = Set(rows)
        if anchor == nil || !rows.contains(anchor!) { anchor = rows.first }
        if cursor == nil || !rows.contains(cursor!) { cursor = rows.last }
    }

    mutating func clear() {
        selected = []
        anchor = nil
        cursor = nil
    }

    // MARK: - Row changes

    /// Drop ids that are no longer visible.
    mutating func prune(to rows: [UUID]) {
        let visible = Set(rows)
        selected.formIntersection(visible)
        if let a = anchor, !visible.contains(a) { anchor = nil }
        if let c = cursor, !visible.contains(c) { cursor = nil }
        if cursor == nil, let first = rows.first(where: { selected.contains($0) }) { cursor = first }
        if anchor == nil { anchor = cursor }
    }

    private func _range(_ a: UUID, _ b: UUID, in rows: [UUID]) -> ClosedRange<Int>? {
        guard let i = rows.firstIndex(of: a), let j = rows.firstIndex(of: b) else { return nil }
        return min(i, j)...max(i, j)
    }
}

extension WorkbenchSelection {
    /// Removes ids whose ancestor is also in `ids`, so cascading operations act once per subtree.
    /// - Parameter parentOf: returns the parent id of an entry.
    static func topmost(_ ids: [UUID], parentOf: (UUID) -> UUID?) -> [UUID] {
        let set = Set(ids)
        return ids.filter { id in
            var p = parentOf(id)
            var seen = Set<UUID>()
            while let pid = p, seen.insert(pid).inserted {
                if set.contains(pid) { return false }
                p = parentOf(pid)
            }
            return true
        }
    }
}
