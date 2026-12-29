//
//  WorkbenchFilterTests.swift
//  StashTests
//

import Testing
@testable import Nustash

/// #49: drag & drop is refused while the Workbench is filtered.
@MainActor
@Suite("WorkbenchViewModel.isFiltered")
struct WorkbenchFilterTests {
    let viewModel = WorkbenchViewModel(
        housekeeper: Housekeeper(synchronizer: SyncHarness(approach: .local).sync),
        wrapper: GroupSelectionWrapper()
    )

    @Test func emptyIsNotFiltered() {
        #expect(!viewModel.filtering)
    }

    @Test func whitespaceSearchIsNotFiltered() {
        viewModel.search = "   "
        #expect(!viewModel.filtering)
    }

    @Test func searchTextIsFiltered() {
        viewModel.search = "swift"
        #expect(viewModel.filtering)
    }

    @Test func hashtagIsFiltered() {
        viewModel.hashtagFilter = "work"
        #expect(viewModel.filtering)
    }

    @Test func emptyHashtagIsNotFiltered() {
        viewModel.hashtagFilter = ""
        #expect(!viewModel.filtering)
    }

    @Test func searchAndHashtagIsFiltered() {
        viewModel.search = "swift"
        viewModel.hashtagFilter = "work"
        #expect(viewModel.filtering)
    }

    @Test func clearingFiltersUnfilters() {
        viewModel.search = "swift"
        viewModel.hashtagFilter = "work"
        viewModel.search = ""
        viewModel.hashtagFilter = nil
        #expect(!viewModel.filtering)
    }
}
