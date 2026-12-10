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
}
