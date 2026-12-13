//
//  HistoryViewModelTests.swift
//  StashTests
//

import Combine
import Foundation
import Testing
@testable import Nustash

@Suite("HistoryViewModel")
@MainActor
struct HistoryViewModelTests {
    let history = PassthroughSubject<[Synchronizer.History.Record], Never>()

    @Test func isClearingUntilClearFinishes() async {
        let gate = Gate()
        let calls = Locked(0)
        let vm = HistoryViewModel(history: history.eraseToAnyPublisher()) {
            calls.mutate { $0 += 1 }
            await gate.wait()
        }
        #expect(!vm.clearing)

        let clearing = Task { await vm.clear() }
        #expect(await eventually { vm.clearing })

        gate.open()
        await clearing.value
        #expect(!vm.clearing)
        #expect(calls.value == 1)
    }

    @Test func secondClearWhilePendingIsIgnored() async {
        let gate = Gate()
        let calls = Locked(0)
        let vm = HistoryViewModel(history: history.eraseToAnyPublisher()) {
            calls.mutate { $0 += 1 }
            await gate.wait()
        }

        let first = Task { await vm.clear() }
        #expect(await eventually { vm.clearing })
        await vm.clear()
        #expect(calls.value == 1)

        gate.open()
        await first.value
        #expect(calls.value == 1)
        #expect(!vm.clearing)
    }

    // MARK: Diff summary (#54)

    typealias Diff = Synchronizer.History.Diff

    private func record(_ outcome: Synchronizer.History.Record.Outcome = .success, diff: Diff?) -> Synchronizer.History.Record {
        Synchronizer.History.Record(id: UUID(), occurredAt: .now, lastOccurredAt: .now, counter: 1,
                                    context: "pull from Dropbox", outcome: outcome, sidecar: nil, diff: diff)
    }

    @Test func summaryCountsAddedAndRemovedLines() {
        #expect(record(diff: Diff.make(old: "a\nb\n", new: "c\n")).diffSummary == "+1 −2")
    }

    @Test func summaryForIdenticalDocuments() {
        #expect(record(diff: Diff.make(old: "a", new: "a")).diffSummary == "No changes")
    }

    @Test func summaryForTooLargeDiff() {
        let big = Array(repeating: "a", count: 20_001).joined(separator: "\n")
        #expect(record(diff: Diff.make(old: big, new: "")).diffSummary == "Diff too large")
    }

    @Test func noSummaryWithoutDiff() {
        #expect(record(diff: nil).diffSummary == nil)
    }
}
