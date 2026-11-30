//
//  WorkbenchSelectionTests.swift
//  StashTests
//

import Foundation
import Testing
@testable import Nustash

@Suite("WorkbenchSelection")
struct WorkbenchSelectionTests {
    let rows = (0..<6).map { _ in UUID() }

    @Test func clickSelectsOnlyThatRow() {
        var s = WorkbenchSelection()
        s.click(rows[0])
        s.click(rows[2])
        #expect(s.selected == [rows[2]])
        #expect(s.anchor == rows[2])
        #expect(s.cursor == rows[2])
    }

    @Test func commandClickToggles() {
        var s = WorkbenchSelection()
        s.click(rows[0])
        s.commandClick(rows[3])
        #expect(s.selected == [rows[0], rows[3]])
        #expect(s.cursor == rows[3])
        s.commandClick(rows[3])
        #expect(s.selected == [rows[0]])
        s.commandClick(rows[0])
        #expect(s.isEmpty)
    }

    @Test func shiftClickSelectsRangeFromAnchor() {
        var s = WorkbenchSelection()
        s.click(rows[1])
        s.shiftClick(rows[4], in: rows)
        #expect(s.selected == Set(rows[1...4]))
        s.shiftClick(rows[0], in: rows)
        #expect(s.selected == Set(rows[0...1]))
        #expect(s.anchor == rows[1])
        #expect(s.cursor == rows[0])
    }

    @Test func shiftClickWithoutAnchorActsAsClick() {
        var s = WorkbenchSelection()
        s.shiftClick(rows[2], in: rows)
        #expect(s.selected == [rows[2]])
    }

    @Test func shiftClickAfterCommandClickUsesNewAnchor() {
        var s = WorkbenchSelection()
        s.click(rows[0])
        s.commandClick(rows[3])
        s.shiftClick(rows[5], in: rows)
        #expect(s.selected == Set(rows[3...5]))
    }

    @Test func moveCollapsesAndWraps() {
        var s = WorkbenchSelection()
        s.move(.down, in: rows)
        #expect(s.selected == [rows[0]])
        s.selectAll(rows)
        s.click(rows[5])
        s.move(.down, in: rows)
        #expect(s.selected == [rows[0]])
        s.move(.up, in: rows)
        #expect(s.selected == [rows[5]])
    }

    @Test func moveUpFromNothingSelectsLast() {
        var s = WorkbenchSelection()
        s.move(.up, in: rows)
        #expect(s.selected == [rows[5]])
    }

    @Test func extendGrowsAndShrinks() {
        var s = WorkbenchSelection()
        s.click(rows[2])
        s.extend(.down, in: rows)
        s.extend(.down, in: rows)
        #expect(s.selected == Set(rows[2...4]))
        s.extend(.up, in: rows)
        #expect(s.selected == Set(rows[2...3]))
        s.extend(.up, in: rows)
        s.extend(.up, in: rows)
        #expect(s.selected == Set(rows[1...2]))
    }

    @Test func extendDoesNotWrap() {
        var s = WorkbenchSelection()
        s.click(rows[5])
        s.extend(.down, in: rows)
        #expect(s.selected == [rows[5]])
    }

    @Test func selectAllAndClear() {
        var s = WorkbenchSelection()
        s.selectAll(rows)
        #expect(s.count == rows.count)
        s.clear()
        #expect(s.isEmpty)
        #expect(s.anchor == nil && s.cursor == nil)
    }

    @Test func pruneDropsHiddenRows() {
        var s = WorkbenchSelection()
        s.click(rows[1])
        s.shiftClick(rows[3], in: rows)
        let visible = [rows[0], rows[2], rows[4]]
        s.prune(to: visible)
        #expect(s.selected == [rows[2]])
        #expect(s.cursor == rows[2])
        #expect(s.anchor == rows[2])
    }

    @Test func orderedFollowsRows() {
        var s = WorkbenchSelection()
        s.click(rows[4])
        s.commandClick(rows[1])
        #expect(s.ordered(in: rows) == [rows[1], rows[4]])
    }

    @Test func topmostDropsDescendantsOfSelectedGroups() {
        // g0 > g1 > b2 ; b3 at root ; g4 > b5
        let parents: [UUID: UUID] = [rows[1]: rows[0], rows[2]: rows[1], rows[5]: rows[4]]
        let result = WorkbenchSelection.topmost([rows[0], rows[2], rows[3], rows[5]]) { parents[$0] }
        #expect(result == [rows[0], rows[3], rows[5]])
    }
}
