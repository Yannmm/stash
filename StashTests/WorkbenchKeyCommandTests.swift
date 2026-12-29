//
//  WorkbenchKeyCommandTests.swift
//  StashTests
//

import AppKit
import Foundation
import Testing
@testable import Nustash

/// #20: Finder-style Workbench list keys.
@Suite("WorkbenchKeyCommand")
struct WorkbenchKeyCommandTests {
    typealias K = WorkbenchKeyCommand.KeyCode

    private func cmd(_ key: UInt16, _ flags: NSEvent.ModifierFlags = []) -> WorkbenchKeyCommand? {
        WorkbenchKeyCommand.command(keyCode: key, modifiers: flags)
    }

    @Test func commandNIsNewBookmark() {
        #expect(cmd(K.n, .command) == .newBookmark)
    }

    @Test func shiftCommandNIsNewGroup() {
        #expect(cmd(K.n, [.shift, .command]) == .newGroup)
    }

    @Test func plainOrOtherModifiedNIsUnbound() {
        #expect(cmd(K.n) == nil)
        #expect(cmd(K.n, [.option, .command]) == nil)
        #expect(cmd(K.n, [.control, .command]) == nil)
    }

    @Test func returnEnterAndCommandIAreEdit() {
        #expect(cmd(K.returnKey) == .edit)
        #expect(cmd(K.enter) == .edit)
        #expect(cmd(K.i, .command) == .edit)
        #expect(cmd(K.i) == nil)
        #expect(cmd(K.returnKey, .command) == nil)
    }

    @Test func commandDeleteIsDeleteButPlainDeleteIsUnbound() {
        #expect(cmd(K.delete, .command) == .delete)
        #expect(cmd(K.forwardDelete, .command) == .delete)
        #expect(cmd(K.delete) == nil)
        #expect(cmd(K.forwardDelete) == nil)
    }

    @Test func existingListKeysAreUnchanged() {
        #expect(cmd(K.up) == .moveSelection(.up))
        #expect(cmd(K.down) == .moveSelection(.down))
        #expect(cmd(K.up, .shift) == .extendSelection(.up))
        #expect(cmd(K.down, .shift) == .extendSelection(.down))
        #expect(cmd(K.up, .option) == nil)
        #expect(cmd(K.a, .command) == .selectAll)
        #expect(cmd(K.space) == .open)
        #expect(cmd(K.escape) == .clearSelection)
    }

    @Test func ignoresCapsLockNumericPadAndFunctionFlags() {
        #expect(cmd(K.n, [.command, .capsLock]) == .newBookmark)
        #expect(cmd(K.enter, .numericPad) == .edit)
        #expect(cmd(K.down, [.numericPad, .function]) == .moveSelection(.down))
    }
}

/// #20: create requests and selecting the newly created row.
@MainActor
@Suite("WorkbenchViewModel create")
struct WorkbenchCreateTests {
    let housekeeper = Housekeeper(synchronizer: SyncHarness(approach: .local).sync)
    let wrapper = GroupSelectionWrapper()
    let viewModel: WorkbenchViewModel

    init() {
        viewModel = WorkbenchViewModel(housekeeper: housekeeper, wrapper: wrapper)
    }

    private func bookmark(_ name: String, parent: UUID? = nil, tags: [String] = []) -> Bookmark {
        Bookmark(id: UUID(), name: name, parentId: parent, url: URL(string: "https://\(name).example")!,
                 hashtags: .init(tags))
    }

    /// Simulates the editor's save + onCreate.
    private func create(_ entry: any Entry) {
        housekeeper.storedEntries.insert(entry, at: 0)
        viewModel.didCreate(entry.id)
    }

    @Test func emptyOnlyWhenNoEntriesAtAll() async {
        #expect(viewModel.isEmpty)
        let g = Group(id: UUID(), name: "G", parentId: nil, hashtags: nil)
        housekeeper.storedEntries = [g]
        #expect(!viewModel.isEmpty)
        // Viewing the (empty) group still isn't "empty".
        wrapper.selection = g.id
        #expect(!viewModel.isEmpty)
    }

    @Test func requestCreateUsesAddTarget() async {
        let g = Group(id: UUID(), name: "G", parentId: nil, hashtags: nil)
        housekeeper.storedEntries = [g]
        wrapper.selection = g.id
        viewModel.requestCreate(.bookmark)
        #expect(viewModel.creating?.type == .bookmark)
        #expect(viewModel.creating?.parentId == g.id)
    }

    @Test func requestCreateWithExplicitRootParent() async {
        viewModel.requestCreate(.directory, parentId: nil)
        #expect(viewModel.creating?.type == .directory)
        #expect(viewModel.creating?.parentId == nil)
    }

    @Test func visibleNewRowIsSelected() async {
        housekeeper.storedEntries = [bookmark("a")]
        #expect(await eventually { viewModel.rows.count == 1 })
        let b = bookmark("b")
        create(b)
        #expect(await eventually { viewModel.selection.single == b.id })
    }

    @Test func hiddenNewRowStaysUnselectedAfterFilterCleared() async {
        housekeeper.storedEntries = [bookmark("swift")]
        viewModel.search = "swift"
        #expect(await eventually { viewModel.rows.count == 1 })
        let b = bookmark("rust")
        create(b)
        #expect(await eventually { housekeeper.storedEntries.count == 2 })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(viewModel.selection.isEmpty)

        viewModel.search = ""
        #expect(await eventually { viewModel.rows.count == 2 })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(viewModel.selection.isEmpty)
    }
}
