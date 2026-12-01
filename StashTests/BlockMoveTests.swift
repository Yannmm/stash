//
//  BlockMoveTests.swift
//  StashTests
//

import Foundation
import Testing
@testable import Nustash

@Suite("BlockMove")
struct BlockMoveTests {
    // Tree (flat order):
    // g1
    //   b1
    //   g2
    //     b2
    // b3
    // g3
    //   b4
    let g1 = UUID(), b1 = UUID(), g2 = UUID(), b2 = UUID(), b3 = UUID(), g3 = UUID(), b4 = UUID()

    var entries: [any Entry] {
        [
            Group(id: g1, name: "g1", parentId: nil),
            Bookmark(id: b1, name: "b1", parentId: g1, url: URL(string: "https://a.com")!),
            Group(id: g2, name: "g2", parentId: g1),
            Bookmark(id: b2, name: "b2", parentId: g2, url: URL(string: "https://b.com")!),
            Bookmark(id: b3, name: "b3", parentId: nil, url: URL(string: "https://c.com")!),
            Group(id: g3, name: "g3", parentId: nil),
            Bookmark(id: b4, name: "b4", parentId: g3, url: URL(string: "https://d.com")!),
        ]
    }

    private func moved(_ outcome: BlockMove.Outcome) -> [any Entry]? {
        if case .moved(let result) = outcome { return result }
        return nil
    }

    private func children(of parent: UUID?, in list: [any Entry]) -> [UUID] {
        list.filter { $0.parentId == parent }.map(\.id)
    }

    @Test func crossParentBlockBeforeKeepsOrderAndReparents() throws {
        let result = try #require(moved(BlockMove.apply([b1, b2], anchor: b3, position: .before, in: entries)))
        #expect(children(of: nil, in: result) == [g1, b1, b2, b3, g3])
        #expect(children(of: g2, in: result).isEmpty)
    }

    @Test func crossParentBlockAfter() throws {
        let result = try #require(moved(BlockMove.apply([b1, b3], anchor: b4, position: .after, in: entries)))
        #expect(children(of: g3, in: result) == [b4, b1, b3])
        #expect(children(of: g1, in: result) == [g2])
    }

    @Test func inPutsBlockFirstInsideGroup() throws {
        let result = try #require(moved(BlockMove.apply([b1, b3], anchor: g3, position: .in, in: entries)))
        #expect(children(of: g3, in: result) == [b1, b3, b4])
    }

    @Test func inOnBookmarkIsRefused() {
        guard case .refused = BlockMove.apply([b1, b2], anchor: b3, position: .in, in: entries) else {
            Issue.record("expected refusal"); return
        }
    }

    @Test func selectedDescendantsAreDeduped() throws {
        // g2 and its child b2 both selected: only g2 moves, b2 stays inside it.
        let result = try #require(moved(BlockMove.apply([g2, b2, b3], anchor: g3, position: .in, in: entries)))
        #expect(children(of: g3, in: result) == [g2, b3, b4])
        #expect(children(of: g2, in: result) == [b2])
    }

    @Test func anchorInsideDraggedSubtreeIsRefused() {
        guard case .refused = BlockMove.apply([g1, b3], anchor: b2, position: .before, in: entries) else {
            Issue.record("expected refusal"); return
        }
        #expect(!BlockMove.isValid([g1, b3], anchor: g2, position: .in, in: entries))
    }

    @Test func anchorBeingDraggedIsRefused() {
        guard case .refused = BlockMove.apply([b1, b3], anchor: b3, position: .after, in: entries) else {
            Issue.record("expected refusal"); return
        }
    }

    @Test func noOpDropIsUnchanged() {
        // [b3, g3] dropped right after g1 (root) is where they already are.
        guard case .unchanged = BlockMove.apply([b3, g3], anchor: g1, position: .after, in: entries) else {
            Issue.record("expected unchanged"); return
        }
    }

    @Test func singleIdMatchesLegacyMove() throws {
        // Legacy single move: b3 before g1 → b3 becomes first root.
        let result = try #require(moved(BlockMove.apply([b3], anchor: g1, position: .before, in: entries)))
        #expect(result.map(\.id) == [b3, g1, b1, g2, b2, g3, b4])
        // Legacy `.in`: right after the anchor, parented to it.
        let inResult = try #require(moved(BlockMove.apply([b3], anchor: g3, position: .in, in: entries)))
        #expect(inResult.map(\.id) == [g1, b1, g2, b2, g3, b3, b4])
        #expect(inResult.first { $0.id == b3 }?.parentId == g3)
    }
}
