//
//  HistoryDiffTests.swift
//  StashTests
//

import Foundation
import Testing
@testable import Nustash

@Suite("History diff")
struct HistoryDiffTests {
    typealias Diff = Synchronizer.History.Diff

    @Test func identicalDocumentsHaveNoChanges() {
        let d = Diff.make(old: "a\nb\nc\n", new: "a\nb\nc\n")
        #expect(d.hunks.isEmpty)
        #expect(d.added == 0 && d.removed == 0)
        #expect(!d.tooLarge && d.omitted == 0)
    }

    @Test func changedLineHasThreeLinesOfContext() {
        let old = (1...9).map { "l\($0)" }.joined(separator: "\n")
        let new = old.replacingOccurrences(of: "l5", with: "L5")
        let d = Diff.make(old: old, new: new)
        #expect(d.added == 1 && d.removed == 1)
        #expect(d.hunks == [
            .init(oldStart: 2, newStart: 2, lines: [
                .init(kind: .context, text: "l2"),
                .init(kind: .context, text: "l3"),
                .init(kind: .context, text: "l4"),
                .init(kind: .removed, text: "l5"),
                .init(kind: .added, text: "L5"),
                .init(kind: .context, text: "l6"),
                .init(kind: .context, text: "l7"),
                .init(kind: .context, text: "l8"),
            ]),
        ])
    }

    @Test func insertionAtStartAndEnd() {
        let d = Diff.make(old: "a\nb\n", new: "x\na\nb\ny\n")
        #expect(d.added == 2 && d.removed == 0)
        #expect(d.hunks.count == 1)
        #expect(d.hunks[0].oldStart == 1 && d.hunks[0].newStart == 1)
        #expect(d.hunks[0].lines.map(\.kind) == [.added, .context, .context, .added])
    }

    @Test func emptyOldSideIsAllAdded() {
        let d = Diff.make(old: "", new: "a\nb\n")
        #expect(d.added == 2 && d.removed == 0)
        #expect(d.hunks == [.init(oldStart: 1, newStart: 1, lines: [
            .init(kind: .added, text: "a"), .init(kind: .added, text: "b"),
        ])])
    }

    @Test func emptyNewSideIsAllRemoved() {
        let d = Diff.make(old: "a\nb\n", new: "")
        #expect(d.added == 0 && d.removed == 2)
        #expect(d.hunks.map(\.oldCount) == [2])
        #expect(d.hunks.map(\.newCount) == [0])
    }

    @Test func reorderIsAChange() {
        let d = Diff.make(old: "a\nb\nc\n", new: "b\na\nc\n")
        #expect(!d.isEmpty)
        #expect(d.added == 1 && d.removed == 1)
    }

    @Test func nearbyChangesShareAHunk() {
        // 6 unchanged lines between two changes: the two context windows touch, one hunk
        let old = (1...20).map { "l\($0)" }
        var new = old
        new[4] = "X"   // line 5
        new[11] = "Y"  // line 12
        let d = Diff.make(old: old.joined(separator: "\n"), new: new.joined(separator: "\n"))
        #expect(d.hunks.count == 1)
        #expect(d.hunks[0].oldStart == 2)
        #expect(d.hunks[0].oldCount == 14)  // lines 2...15
    }

    @Test func distantChangesAreSeparateHunks() {
        let old = (1...30).map { "l\($0)" }
        var new = old
        new[2] = "X"   // line 3
        new[24] = "Y"  // line 25
        let d = Diff.make(old: old.joined(separator: "\n"), new: new.joined(separator: "\n"))
        #expect(d.hunks.map(\.oldStart) == [1, 22])
        #expect(d.hunks.map(\.newStart) == [1, 22])
        #expect(d.hunks.map(\.oldCount) == [6, 7])
    }

    @Test func lineNumbersShiftAfterInsertions() {
        let old = (1...30).map { "l\($0)" }
        var new = old
        new.insert(contentsOf: ["n1", "n2"], at: 2)  // after line 2
        new[26] = "Y"                                // old line 25
        let d = Diff.make(old: old.joined(separator: "\n"), new: new.joined(separator: "\n"))
        #expect(d.hunks.count == 2)
        #expect(d.hunks[1].oldStart == 22)
        #expect(d.hunks[1].newStart == 24)
    }

    @Test func crlfLineEndingsAreIgnored() {
        #expect(Diff.make(old: "a\r\nb\r\n", new: "a\nb\n").isEmpty)
    }

    @Test func storedTextIsCappedWithTrueTotals() {
        let line = String(repeating: "x", count: 1023)  // 1 KB with the newline
        let new = Array(repeating: line, count: 300).joined(separator: "\n")
        let d = Diff.make(old: "", new: new)
        #expect(d.added == 300)
        let kept = d.hunks.flatMap(\.lines).count
        #expect(kept == 256)
        #expect(d.omitted == 44)
    }

    @Test func tooManyLinesAreNotDiffed() {
        let half = Array(repeating: "a", count: 10_000).joined(separator: "\n")
        #expect(!Diff.make(old: half, new: half).tooLarge)
        let d = Diff.make(old: half, new: half + "\nb")
        #expect(d.tooLarge)
        #expect(d.hunks.isEmpty)
        #expect(!d.isEmpty)
    }
}
