//
//  CascadeJudge.swift
//  Stash
//
//  Created by Rayman on 2026/2/11.
//

import Foundation

protocol LeveledIdentifiable: Identifiable where ID == UUID {
    var level: Int { get }
    
    var expanded: Bool { get }
}

protocol CascadeJudge {
    associatedtype Row: LeveledIdentifiable
    
    var rows: [Row] { get }
    
    var entries: [any Entry] { get }
    
    func update(_ entries: [any Entry])
}

enum CascadeOrder {
    case up
    case down
    case none
}

extension CascadeJudge {
    func cascade(from subjectId: UUID, to anchorId: UUID) -> CascadeOrder {
        guard let hostIndex = rows.firstIndex(where: { $0.id == anchorId }),
              let guestIndex = rows.firstIndex(where: { $0.id == subjectId }),
              hostIndex != guestIndex,
              rows[hostIndex].level != rows[guestIndex].level else {
            return .none
        }
        
        if hostIndex < guestIndex {
            for row in rows[(hostIndex + 1)...guestIndex].reversed() {
                if row.level <= rows[hostIndex].level {
                    return .none
                }
            }
        } else {
            for row in rows[(guestIndex + 1)...hostIndex].reversed() {
                if row.level <= rows[guestIndex].level {
                    return .none
                }
            }
        }
        
        if (guestIndex > hostIndex) {
            return .down
        } else {
            return .up
        }
    }
    
    func strideCount(_ id: UUID) -> Int {
        guard let index = rows.firstIndex(where: { $0.id == id }), rows[index].expanded else { return 0 }
        let level = rows[index].level
        var count = 0
        for row in rows[(index + 1)...] {
            guard level < row.level else { break }
            count += 1
        }
        
        return count
    }
    
    func move(_ subjectId: UUID, relativeTo anchorId: UUID, position: DragPosition) {
        move([subjectId], relativeTo: anchorId, position: position)
    }

    /// Whether `ids` may be moved into `groupId`, or to the top level when nil (Sidebar drop, #53 / #57).
    func canMove(_ ids: [UUID], into groupId: UUID?) -> Bool {
        BlockMove.isValidInto(ids, group: groupId, in: entries)
    }

    /// Moves `ids` into `groupId` (nil = top level): entries not yet its direct children go first, in the given order. Single write.
    func move(_ ids: [UUID], into groupId: UUID?) {
        guard case .moved(let result) = BlockMove.applyInto(ids, group: groupId, in: entries) else { return }
        update(result)
    }

    /// Moves `ids` (in visual order) as one block, with a single write. Does nothing if the move is refused or changes nothing.
    func move(_ ids: [UUID], relativeTo anchorId: UUID, position: DragPosition) {
        guard case .moved(let result) = BlockMove.apply(ids, anchor: anchorId, position: position, in: entries) else { return }
        update(result)
    }
}
