//
//  HousekeeperTests.swift
//  StashTests
//

import Combine
import Foundation
import Testing
@testable import Nustash

@Suite("Housekeeper loading")
struct HousekeeperLoadTests {

    /// #52: entries loaded in the background must be published on the main thread,
    /// or main-thread subscribers (the status bar menu) can apply a stale snapshot last.
    @MainActor
    @Test func loadedEntriesArePublishedOnMain() async throws {
        let h = SyncHarness(approach: .local)
        // No document yet, so the load kicked off by init publishes nothing.
        let hk = Housekeeper(synchronizer: h.sync)

        let threads = Locked<[Bool]>([])
        let cancellable = hk.$storedEntries
            .dropFirst()
            .filter { !$0.isEmpty }
            .sink { _ in threads.mutate { $0.append(Thread.isMainThread) } }
        defer { cancellable.cancel() }

        let json: [[String: Any]] = [
            ["type": "bookmark", "name": "A", "url": "https://a.example", "id": UUID().uuidString, "hashtags": []],
            ["type": "bookmark", "name": "B", "url": "https://b.example", "id": UUID().uuidString, "hashtags": []],
        ]
        h.local.seed(makeSidecar(), try Dominator().compose(json))
        hk.reload()

        #expect(await eventually { !threads.value.isEmpty })
        #expect(hk.storedEntries.count == 2)
        #expect(threads.value.allSatisfy { $0 }, "storedEntries published off the main thread")
    }
}
