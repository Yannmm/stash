//
//  SynchronizerTests.swift
//  StashTests
//

import Foundation
import Testing
@testable import Nustash

// MARK: - Reconcile rules (poll tick path)

@Suite("Reconcile rules via poll tick")
struct ReconcileRuleTests {

    @Test func bothMissingDoesNothing() async {
        let h = SyncHarness()
        h.remote.tick()
        await h.settle()
        #expect(h.log.mutations().isEmpty)
        #expect(h.local.storedSidecar.value == nil)
        #expect(h.remote.storedSidecar.value == nil)
    }

    @Test func onlyLocalPushes() async {
        let h = SyncHarness()
        let l = makeSidecar(10)
        h.local.seed(l, "local")
        h.remote.tick()
        #expect(await eventually { h.remote.storedSidecar.value == l })
        #expect(h.remote.storedDocument.value == data("local"))
    }

    @Test func onlyRemotePulls() async {
        let h = SyncHarness()
        let r = makeSidecar(10)
        h.remote.seed(r, "remote")
        h.remote.tick()
        #expect(await eventually { h.local.storedSidecar.value == r })
        #expect(h.local.html == "remote")
        #expect(h.changes.value == 1)
    }

    @Test func sameUidDoesNothing() async {
        let h = SyncHarness()
        let s = makeSidecar(10)
        h.local.seed(s, "same")
        h.remote.seed(s, "same")
        h.remote.tick()
        await h.settle()
        #expect(h.log.mutations().isEmpty)
        #expect(!h.log.all.contains("dropbox.document"))
    }

    @Test func remoteNewerPulls() async {
        let h = SyncHarness()
        h.local.seed(makeSidecar(10), "old")
        let r = makeSidecar(20)
        h.remote.seed(r, "new")
        h.remote.tick()
        #expect(await eventually { h.local.storedSidecar.value == r })
        #expect(h.local.html == "new")
    }

    @Test func localNewerPushes() async {
        let h = SyncHarness()
        let l = makeSidecar(20)
        h.local.seed(l, "new")
        h.remote.seed(makeSidecar(10), "old")
        h.remote.tick()
        #expect(await eventually { h.remote.storedSidecar.value == l })
        #expect(h.remote.storedDocument.value == data("new"))
        #expect(h.local.html == "new")
    }

    @Test func timestampTieWithDifferentUidPulls() async {
        let h = SyncHarness()
        h.local.seed(makeSidecar(10), "local")
        let r = makeSidecar(10)
        h.remote.seed(r, "remote")
        h.remote.tick()
        #expect(await eventually { h.local.storedSidecar.value == r })
        #expect(h.local.html == "remote")
    }

    @Test func emptyLocalDocumentIsNotPushed() async {
        let h = SyncHarness()
        let l = makeSidecar(20)
        h.local.seed(l, "")
        h.remote.seed(makeSidecar(10), "remote")
        h.remote.tick()
        await h.settle()
        #expect(h.log.mutations().isEmpty)
        #expect(h.remote.storedDocument.value == data("remote"))
        #expect(await eventually { h.history.records.contains { $0.context == "push to Dropbox" && $0.outcome == .trivial(reason: "local document is empty") } })
    }

    @Test func localSidecarWithoutDocumentIsNotPushed() async {
        let h = SyncHarness()
        h.local.seed(makeSidecar(20), nil)
        h.remote.tick()
        await h.settle()
        #expect(h.log.mutations().isEmpty)
    }

    @Test func emptyRemoteDocumentIsNotPulled() async {
        let h = SyncHarness()
        h.local.seed(makeSidecar(10), "keep me")
        h.remote.seed(makeSidecar(20), "")
        h.remote.tick()
        await h.settle()
        #expect(h.local.html == "keep me")
        #expect(h.log.mutations().isEmpty)
        #expect(await eventually { h.history.records.contains { $0.context == "pull from Dropbox" && $0.outcome == .trivial(reason: "remote document is empty") } })
    }

    @Test func missingRemoteDocumentSurfacesError() async {
        let h = SyncHarness()
        h.local.seed(makeSidecar(10), "keep me")
        h.remote.seed(makeSidecar(20), nil)
        h.remote.tick()
        #expect(await eventually { h.hasError(containing: "reconcile") })
        #expect(h.local.html == "keep me")
    }

    @Test func pushFailureSurfacesErrorAndKeepsLocal() async {
        let h = SyncHarness()
        h.local.seed(makeSidecar(20), "local")
        h.remote.sendError.value = FakeError(message: "quota exceeded")
        h.remote.tick()
        #expect(await eventually { h.hasError(containing: "quota exceeded") })
        #expect(h.local.html == "local")
        #expect(h.remote.storedSidecar.value == nil)
    }

    @Test func pushFailureIsRetriedOnNextTick() async {
        let h = SyncHarness()
        let l = makeSidecar(20)
        h.local.seed(l, "local")
        h.remote.sendError.value = FakeError(message: "offline")
        h.remote.tick()
        #expect(await eventually { h.log.all.contains("dropbox.sendFailed") })
        h.remote.sendError.value = nil
        #expect(await h.remote.tick { h.remote.storedSidecar.value == l })
    }

    @Test func pullFailureSurfacesErrorAndKeepsLocal() async {
        let h = SyncHarness()
        h.local.seed(makeSidecar(10), "keep me")
        h.remote.seed(makeSidecar(20), "remote")
        h.remote.documentError.value = FakeError(message: "network down")
        h.remote.tick()
        #expect(await eventually { h.hasError(containing: "network down") })
        #expect(h.local.html == "keep me")
    }

    @Test func pushAndPullAreLoggedToHistory() async {
        let h = SyncHarness()
        let r = makeSidecar(10)
        h.remote.seed(r, "remote")
        h.remote.tick()
        #expect(await eventually { h.history.records.contains { $0.context == "pull from Dropbox" && $0.outcome == .success } })

        let l = makeSidecar(30)
        h.local.seed(l, "local")
        #expect(await h.remote.tick { h.history.records.contains { $0.context == "push to Dropbox" && $0.outcome == .success } })
    }

    @Test func reconcileConvergesWithoutPingPong() async {
        let h = SyncHarness()
        h.local.seed(makeSidecar(20), "local")
        h.remote.seed(makeSidecar(10), "remote")
        h.remote.tick()
        #expect(await eventually { h.log.mutations().count == 1 })
        for _ in 0..<5 {
            h.remote.tick()
            await h.settle(.milliseconds(50))
        }
        #expect(h.log.mutations().count == 1)
    }
}

// MARK: - Readiness path

@Suite("Reconcile on readiness")
struct ReadinessTests {

    @Test func readyFetchesRemoteSidecarAndPulls() async {
        let h = SyncHarness()
        let r = makeSidecar(20)
        h.remote.seed(r, "remote")
        h.local.seed(makeSidecar(10), "local")
        h.remote.setReady(true)
        #expect(await eventually { h.local.storedSidecar.value == r })
        #expect(h.log.all.contains("dropbox.sidecar"))
    }

    @Test func readyPushesWhenRemoteMissing() async {
        let h = SyncHarness()
        let l = makeSidecar(10)
        h.local.seed(l, "local")
        h.remote.setReady(true)
        #expect(await eventually { h.remote.storedSidecar.value == l })
    }

    @Test func readyAtStartupReconciles() async {
        let h = SyncHarness(ready: true)
        let l = makeSidecar(10)
        h.local.seed(l, "local")
        #expect(await eventually { h.remote.storedSidecar.value == l })
    }

    @Test func notReadyDoesNothing() async {
        let h = SyncHarness()
        h.local.seed(makeSidecar(10), "local")
        h.remote.setReady(false)
        await h.settle(.milliseconds(800))
        #expect(h.log.mutations().isEmpty)
        #expect(!h.log.all.contains("dropbox.sidecar"))
    }

    @Test func remoteSidecarErrorSurfaces() async {
        let h = SyncHarness()
        h.local.seed(makeSidecar(10), "local")
        h.remote.sidecarError.value = FakeError(message: "unauthorized")
        h.remote.setReady(true)
        #expect(await eventually { h.hasError(containing: "unauthorized") })
        #expect(h.log.mutations().isEmpty)
    }
}

// MARK: - Approach switching

@Suite("Approach switching")
struct ApproachTests {

    @Test func localApproachIgnoresRemoteTicks() async {
        let h = SyncHarness(approach: .local)
        h.local.seed(makeSidecar(10), "local")
        h.remote.tick()
        h.other.tick()
        await h.settle()
        #expect(h.log.mutations().isEmpty)
    }

    @Test func ticksFromInactiveProviderAreIgnored() async {
        let h = SyncHarness(approach: .dropbox)
        h.other.seed(makeSidecar(50), "baidu")
        h.other.tick()
        await h.settle()
        #expect(h.local.storedSidecar.value == nil)
    }

    @Test func switchingRoutesTicksToNewProvider() async {
        let h = SyncHarness(approach: .dropbox)
        h.sync.setApproach(.baidupan)
        await h.settle(.milliseconds(50))
        let r = makeSidecar(50)
        h.other.seed(r, "baidu")
        h.other.tick()
        #expect(await eventually { h.local.storedSidecar.value == r })

        h.remote.seed(makeSidecar(100), "dropbox")
        h.remote.tick()
        await h.settle()
        #expect(h.local.html == "baidu")
    }

    @Test func reconcileUsesProviderThatEmittedTheTick() async {
        let h = SyncHarness(approach: .dropbox)
        let gate = Gate()
        h.remote.documentGate = gate
        let r = makeSidecar(50)
        h.remote.seed(r, "dropbox")
        h.other.seed(makeSidecar(60), "baidu")
        h.remote.tick()
        #expect(await eventually { h.log.all.contains("dropbox.document") })
        h.sync.setApproach(.baidupan)
        gate.open()
        #expect(await eventually { h.local.storedSidecar.value == r })
        #expect(h.local.html == "dropbox")
        #expect(!h.log.all.contains("baidupan.document"))
    }
}

// MARK: - Save

@Suite("Save")
struct SaveTests {

    @Test func saveWritesLocallyAndPushes() async {
        let h = SyncHarness()
        h.sync.save(document: "<html>1</html>")
        #expect(await eventually { h.remote.storedDocument.value == data("<html>1</html>") })
        #expect(h.local.html == "<html>1</html>")
        #expect(h.remote.storedSidecar.value == h.local.storedSidecar.value)
        #expect(await eventually { h.history.records.contains { $0.context == "push to Dropbox" && $0.outcome == .success } })
    }

    @Test func saveOnLocalApproachOnlyWritesLocally() async {
        let h = SyncHarness(approach: .local)
        h.sync.save(document: "<html>1</html>")
        #expect(await eventually { h.local.html == "<html>1</html>" })
        await h.settle(.milliseconds(100))
        #expect(!h.log.all.contains { $0.hasPrefix("send") })
    }

    @Test func failedSavePushIsRecoveredByNextTick() async {
        let h = SyncHarness()
        h.remote.sendError.value = FakeError(message: "offline")
        h.sync.save(document: "<html>offline edit</html>")
        #expect(await eventually { h.hasError(containing: "offline") })
        #expect(h.remote.storedSidecar.value == nil)

        h.remote.sendError.value = nil
        h.remote.tick()
        #expect(await eventually { h.remote.storedDocument.value == data("<html>offline edit</html>") })
        #expect(h.remote.storedSidecar.value == h.local.storedSidecar.value)
    }

    @Test func failedSavePushIsRecoveredOnReadiness() async {
        let h = SyncHarness()
        h.remote.sendError.value = FakeError(message: "offline")
        h.sync.save(document: "<html>offline edit</html>")
        #expect(await eventually { h.log.all.contains("dropbox.sendFailed") })
        h.remote.sendError.value = nil
        h.remote.setReady(true)
        #expect(await eventually { h.remote.storedDocument.value == data("<html>offline edit</html>") })
    }

    @Test func loadReturnsLocalDocument() async {
        let h = SyncHarness()
        #expect(await h.sync.load() == nil)
        h.local.seed(makeSidecar(), "<html>x</html>")
        #expect(await h.sync.load() == "<html>x</html>")
    }

    @Test func loadWithCorruptDataReturnsNil() async {
        let h = SyncHarness()
        h.local.storedSidecar.value = makeSidecar()
        h.local.storedDocument.value = Data([0xFF, 0xFE, 0xFD])
        #expect(await h.sync.load() == nil)
    }
}

// MARK: - Serialization

@Suite("Serialization")
struct SerializationTests {

    @Test func saveDuringPullIsNotClobbered() async {
        let h = SyncHarness()
        let gate = Gate()
        h.remote.documentGate = gate
        h.local.seed(makeSidecar(10), "old")
        h.remote.seed(makeSidecar(20), "remote")
        h.remote.tick()
        #expect(await eventually { h.log.all.contains("dropbox.document") })

        // User saves while the pull is mid-download
        h.sync.save(document: "user edit")
        await h.settle(.milliseconds(100))
        #expect(!h.log.all.contains { $0.hasPrefix("write") })

        gate.open()
        #expect(await eventually { h.remote.storedDocument.value == data("user edit") })
        #expect(h.local.html == "user edit")
        let order = h.log.mutations().map { $0.prefix(4) }
        #expect(order == ["copy", "writ", "send"])
    }

    @Test func ticksAreDroppedWhileOneIsPending() async {
        let h = SyncHarness()
        let gate = Gate()
        h.remote.documentGate = gate
        h.remote.seed(makeSidecar(20), "remote")
        for _ in 0..<10 { h.remote.tick() }
        await h.settle(.milliseconds(100))
        gate.open()
        await h.settle()
        #expect(h.log.all.filter { $0 == "dropbox.document" }.count == 1)
    }

    @Test func savesAreNeverDropped() async {
        let h = SyncHarness()
        for i in 0..<5 {
            h.local.writeOffset.value = TimeInterval(1_000 + i)
            h.sync.save(document: "v\(i)")
        }
        #expect(await eventually { h.log.all.filter { $0.hasPrefix("send") }.count == 5 })
        #expect(h.remote.storedDocument.value == data("v4"))
    }
}

// MARK: - Stale ticks

@Suite("Stale ticks")
struct StaleTickTests {

    /// Regression: a tick queued behind a save carried the remote sidecar read before the push,
    /// so it pulled that old version over the save. Ticks now read the remote when they run.
    @Test func tickQueuedBehindSaveReadsAfterThePush() async {
        let h = SyncHarness()
        let gate = Gate()
        h.remote.documentGate = gate
        // Newer than the save's sidecar, so reconciling against it would pull
        h.remote.seed(makeSidecar(5_000), "old")
        // Hold the lane with a readiness pull, queue a save, then a tick while remote still holds "old"
        h.remote.setReady(true)
        #expect(await eventually { h.log.all.contains("dropbox.document") })
        h.sync.save(document: "<html>new</html>")
        h.remote.tick()
        gate.open()

        #expect(await eventually { h.history.records.last?.outcome == .trivial(reason: "same sidecar") })
        #expect(h.local.html == "<html>new</html>")
        #expect(h.remote.storedSidecar.value == h.local.storedSidecar.value)
        #expect(h.log.mutations().filter { $0.hasPrefix("copy") }.count == 1)
        // The tick's read comes after the save's push
        let ops = h.log.all
        #expect(ops.lastIndex(of: "dropbox.sidecar")! > ops.lastIndex { $0.hasPrefix("send") }!)
    }

    @Test func tickAfterPushReconciles() async {
        let h = SyncHarness()
        h.sync.save(document: "<html>1</html>")
        #expect(await eventually { h.remote.storedDocument.value == data("<html>1</html>") })
        let r = makeSidecar(5_000)
        h.remote.seed(r, "remote")
        h.remote.tick()
        #expect(await eventually { h.local.storedSidecar.value == r })
        #expect(h.local.html == "remote")
    }
}

// MARK: - Tick read failures

@Suite("Tick read failures")
struct TickReadFailureTests {

    @Test func readFailureSurfacesError() async {
        let h = SyncHarness()
        h.remote.sidecarError.value = FakeError(message: "timeout")
        h.remote.tick()
        #expect(await eventually { h.hasError(containing: "timeout") })
        #expect(await eventually { h.history.records.contains { $0.context == "get remote sidecar from Dropbox" } })
        #expect(h.log.mutations().isEmpty)
    }

    @Test func ticksBackOffAfterReadFailure() async {
        let h = SyncHarness()
        h.remote.sidecarError.value = FakeError(message: "offline")
        h.remote.tick()
        #expect(await eventually { h.hasError(containing: "offline") })
        for _ in 0..<5 {
            h.remote.tick()
            await h.settle(.milliseconds(30))
        }
        #expect(h.log.all.filter { $0 == "dropbox.sidecar" }.count == 1)
    }

    @Test func readinessResetsBackoff() async {
        let h = SyncHarness()
        h.remote.sidecarError.value = FakeError(message: "offline")
        h.remote.tick()
        #expect(await eventually { h.hasError(containing: "offline") })

        h.remote.sidecarError.value = nil
        let l = makeSidecar(20)
        h.local.seed(l, "local")
        h.remote.setReady(true)
        #expect(await eventually { h.remote.storedSidecar.value == l })
        h.remote.storedSidecar.value = nil
        #expect(await h.remote.tick { h.log.all.filter { $0.hasPrefix("send") }.count == 2 })
    }
}

// MARK: - Backoff

@Suite("Backoff")
struct BackoffTests {

    private let start = ContinuousClock.now

    @Test func allowsUntilFailure() {
        let b = Synchronizer.Backoff(interval: .seconds(10))
        #expect(b.allows(.dropbox, now: start))
    }

    @Test func windowDoublesPerFailureAndCaps() {
        var b = Synchronizer.Backoff(interval: .seconds(10))
        b.failed(.dropbox, now: start)
        #expect(!b.allows(.dropbox, now: start + .seconds(14)))
        #expect(b.allows(.dropbox, now: start + .seconds(15)))
        b.failed(.dropbox, now: start)
        #expect(!b.allows(.dropbox, now: start + .seconds(34)))
        #expect(b.allows(.dropbox, now: start + .seconds(35)))
        for _ in 0..<10 { b.failed(.dropbox, now: start) }
        #expect(b.allows(.dropbox, now: start + .seconds(315)))
    }

    @Test func otherProviderIsUnaffected() {
        var b = Synchronizer.Backoff(interval: .seconds(10))
        b.failed(.dropbox, now: start)
        #expect(b.allows(.baidupan, now: start))
    }

    @Test func resetClears() {
        var b = Synchronizer.Backoff(interval: .seconds(10))
        b.failed(.dropbox, now: start)
        b.reset()
        #expect(b.allows(.dropbox, now: start))
    }
}

// MARK: - Legacy sidecar dates

@Suite("Legacy sidecar dates")
struct LegacyDateTests {

    private func json(_ seconds: Double) -> Data {
        data(#"{"uid":"\#(UUID().uuidString)","timestamp":\#(seconds),"device":"d"}"#)
    }

    /// Regression: sidecars written as seconds since 1970 decoded 31 years late (2026 became 2057).
    @Test func secondsSince1970IsRepaired() throws {
        let s = try JSONDecoder().decode(Sidecar.self, from: json(1_796_660_324))
        #expect(s.timestamp == Date(timeIntervalSince1970: 1_796_660_324))
    }

    @Test func secondsSince2001IsKept() throws {
        let now = Date()
        let s = try JSONDecoder().decode(Sidecar.self, from: json(now.timeIntervalSinceReferenceDate))
        #expect(s.timestamp == now)
    }

    @Test func roundTripsUnchanged() throws {
        let s = Sidecar.stamp()
        #expect(try JSONDecoder().decode(Sidecar.self, from: JSONEncoder().encode(s)) == s)
    }

    @Test func missingFormatDecodesAsLegacy() throws {
        let s = try JSONDecoder().decode(Sidecar.self, from: json(Date().timeIntervalSinceReferenceDate))
        #expect(s.format == Sidecar.Constant.legacyFormat)
    }

    @Test func stampWritesCurrentFormat() throws {
        let encoded = try JSONEncoder().encode(Sidecar.stamp())
        let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(object["format"] as? Int == Sidecar.Constant.currentFormat)
    }

    /// A relayed sidecar keeps the format of the build that stamped it.
    @Test func legacyFormatRoundTripsUnchanged() throws {
        let s = Sidecar(format: Sidecar.Constant.legacyFormat, uid: UUID(), timestamp: Date(), prettyTimestamp: nil, device: "d")
        #expect(try JSONDecoder().decode(Sidecar.self, from: JSONEncoder().encode(s)) == s)
    }

    /// Current-format dates are trusted as-is, the legacy repair never applies to them.
    @Test func currentFormatIsNotRepaired() throws {
        let raw = 1_796_660_324.0
        let d = data(#"{"format":1,"uid":"\#(UUID().uuidString)","timestamp":\#(raw),"device":"d"}"#)
        let s = try JSONDecoder().decode(Sidecar.self, from: d)
        #expect(s.timestamp == Date(timeIntervalSinceReferenceDate: raw))
    }

    @Test func historyVersionIsRepaired() throws {
        let v = try JSONDecoder().decode(Synchronizer.History.Record.Version.self, from: json(1_796_660_324))
        #expect(v.timestamp == Date(timeIntervalSince1970: 1_796_660_324))
    }
}

// MARK: - Lane

@Suite("Lane")
struct LaneTests {

    @Test func runsOperationsInOrderWithoutOverlap() async {
        let lane = Synchronizer.Lane()
        let order = Locked<[Int]>([])
        let running = Locked(0)
        let overlap = Locked(false)
        for i in 0..<20 {
            lane.enqueue {
                running.mutate { $0 += 1 }
                if running.value > 1 { overlap.value = true }
                try? await Task.sleep(for: .milliseconds(2))
                order.mutate { $0.append(i) }
                running.mutate { $0 -= 1 }
            }
        }
        #expect(await eventually { order.value.count == 20 })
        #expect(order.value == Array(0..<20))
        #expect(!overlap.value)
    }

    @Test func dropsDroppableWhilePending() async {
        let lane = Synchronizer.Lane()
        let gate = Gate()
        let ran = Locked(0)
        lane.enqueue(droppable: true) { await gate.wait(); ran.mutate { $0 += 1 } }
        lane.enqueue(droppable: true) { ran.mutate { $0 += 1 } }
        lane.enqueue(droppable: true) { ran.mutate { $0 += 1 } }
        gate.open()
        #expect(await eventually { ran.value == 1 })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(ran.value == 1)
    }

    @Test func acceptsDroppableAgainAfterCompletion() async {
        let lane = Synchronizer.Lane()
        let ran = Locked(0)
        lane.enqueue(droppable: true) { ran.mutate { $0 += 1 } }
        #expect(await eventually { ran.value == 1 })
        try? await Task.sleep(for: .milliseconds(20))
        lane.enqueue(droppable: true) { ran.mutate { $0 += 1 } }
        #expect(await eventually { ran.value == 2 })
    }

    @Test func nonDroppableIsNeverDropped() async {
        let lane = Synchronizer.Lane()
        let gate = Gate()
        let ran = Locked<[String]>([])
        lane.enqueue(droppable: true) { await gate.wait(); ran.mutate { $0.append("tick") } }
        lane.enqueue { ran.mutate { $0.append("save1") } }
        lane.enqueue(droppable: true) { ran.mutate { $0.append("dropped") } }
        lane.enqueue { ran.mutate { $0.append("save2") } }
        gate.open()
        #expect(await eventually { ran.value.count == 3 })
        #expect(ran.value == ["tick", "save1", "save2"])
    }

    @Test func droppableQueuedBehindSaveCounts() async {
        let lane = Synchronizer.Lane()
        let gate = Gate()
        let ran = Locked<[String]>([])
        lane.enqueue { await gate.wait(); ran.mutate { $0.append("save") } }
        lane.enqueue(droppable: true) { ran.mutate { $0.append("tick1") } }
        lane.enqueue(droppable: true) { ran.mutate { $0.append("tick2") } }
        gate.open()
        #expect(await eventually { ran.value.count == 2 })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(ran.value == ["save", "tick1"])
    }
}

// MARK: - Polling

@Suite("Polling")
struct PollingTests {

    @Test func loopTicksRepeatedly() async {
        let p = FakePoller()
        p.startpol()
        #expect(await eventually { p.ticks.value >= 3 })
        p.pausepol()
    }

    @Test func pauseStopsLoop() async {
        let p = FakePoller()
        p.startpol()
        #expect(await eventually { p.ticks.value >= 1 })
        p.pausepol()
        #expect(p.poltask == nil)
        try? await Task.sleep(for: .milliseconds(100))
        let n = p.ticks.value
        try? await Task.sleep(for: .milliseconds(150))
        #expect(p.ticks.value == n)
    }

    @Test func startIsIdempotent() async {
        let p = FakePoller()
        p.startpol()
        let t = p.poltask
        p.startpol()
        #expect(p.poltask == t)
        p.pausepol()
    }

    @Test func canRestartAfterPause() async {
        let p = FakePoller()
        p.startpol()
        p.pausepol()
        let n = p.ticks.value
        p.startpol()
        #expect(await eventually { p.ticks.value > n })
        p.pausepol()
    }
}

// MARK: - History

@Suite("History")
struct HistoryTests {

    typealias Entry = Synchronizer.History.Record

    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("history_\(UUID().uuidString).json")
    }

    private let failure = Entry.Outcome.failure(message: "timeout")

    @Test func persistsAndReloads() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let h1 = Synchronizer.History(fileURL: url)
        h1.log(context: "push to dropbox", outcome: .success, sidecar: makeSidecar())
        h1.log(context: "pull from dropbox", outcome: .success)
        let h2 = Synchronizer.History(fileURL: url)
        #expect(h2.records == h1.records)
        #expect(h2.records.map(\.context) == ["push to dropbox", "pull from dropbox"])
    }

    @Test func prunesEntriesOlderThanTenDays() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = Locked(Date(timeIntervalSince1970: 1_000_000))
        let h = Synchronizer.History(fileURL: url, now: { clock.value })
        h.log(context: "push", outcome: .success)
        clock.value += 5 * 86_400
        h.log(context: "pull", outcome: .success)
        clock.value += 6 * 86_400
        h.log(context: "save", outcome: .success)
        #expect(h.records.map(\.context) == ["pull", "save"])
    }

    @Test func prunesOnLoad() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = Locked(Date(timeIntervalSince1970: 1_000_000))
        let h1 = Synchronizer.History(fileURL: url, now: { clock.value })
        h1.log(context: "push", outcome: .success)
        clock.value += 11 * 86_400
        #expect(Synchronizer.History(fileURL: url, now: { clock.value }).records.isEmpty)
    }

    @Test func retentionIsJudgedByLastOccurrence() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = Locked(Date(timeIntervalSince1970: 1_000_000))
        let h = Synchronizer.History(fileURL: url, now: { clock.value })
        h.log(context: "dropbox poll", outcome: failure)
        clock.value += 9 * 86_400
        h.log(context: "dropbox poll", outcome: failure)
        clock.value += 2 * 86_400
        h.log(context: "save", outcome: .success)
        #expect(h.records.map(\.context) == ["dropbox poll", "save"])
        #expect(h.records.first?.counter == 2)
    }

    @Test func collapsesConsecutiveIdenticalFailures() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = Locked(Date(timeIntervalSince1970: 1_000_000))
        let h = Synchronizer.History(fileURL: url, now: { clock.value })
        let start = clock.value
        for _ in 0..<3 {
            h.log(context: "dropbox poll", outcome: failure)
            clock.value += 10
        }
        #expect(h.records.count == 1)
        #expect(h.records[0].counter == 3)
        #expect(h.records[0].occurredAt == start)
        #expect(h.records[0].lastOccurredAt == start + 20)
    }

    @Test func differentFailuresDoNotCollapse() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let h = Synchronizer.History(fileURL: url)
        h.log(context: "dropbox poll", outcome: failure)
        h.log(context: "dropbox poll", outcome: .failure(message: "offline"))
        h.log(context: "reconcile", outcome: .failure(message: "offline"))
        #expect(h.records.count == 3)
        #expect(h.records.allSatisfy { $0.counter == 1 })
    }

    @Test func repeatsOfTheSameVersionCollapse() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let h = Synchronizer.History(fileURL: url)
        let s = makeSidecar()
        h.log(context: "reconcile", outcome: .trivial(reason: "same sidecar"), sidecar: s)
        h.log(context: "reconcile", outcome: .trivial(reason: "same sidecar"), sidecar: s)
        #expect(h.records.count == 1)
        #expect(h.records[0].counter == 2)
    }

    @Test func diffPersistsAndReloads() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let diff = Synchronizer.History.Diff.make(old: "a\n", new: "b\n")
        let h1 = Synchronizer.History(fileURL: url)
        h1.log(context: "pull from Dropbox", outcome: .success, sidecar: makeSidecar(), diff: diff)
        #expect(Synchronizer.History(fileURL: url).records.first?.diff == diff)
    }

    @Test func recordWithoutDiffFieldDecodes() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        // Written by builds before #54
        let json = #"[{"id":"\#(UUID().uuidString)","occurredAt":0,"lastOccurredAt":\#(Date().timeIntervalSinceReferenceDate),"counter":1,"context":"push to Dropbox","outcome":{"success":{}}}]"#
        try Data(json.utf8).write(to: url)
        let h = Synchronizer.History(fileURL: url)
        #expect(h.records.count == 1)
        #expect(h.records.first?.diff == nil)
    }

    @Test func successfulTransfersNeverCollapse() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let h = Synchronizer.History(fileURL: url)
        let s = makeSidecar()
        let empty = Synchronizer.History.Diff.make(old: "a", new: "a")
        h.log(context: "push to Dropbox", outcome: .success, sidecar: s, diff: empty)
        h.log(context: "push to Dropbox", outcome: .success, sidecar: s, diff: empty)
        #expect(h.records.count == 2)
        #expect(h.records.allSatisfy { $0.counter == 1 })
    }

    @Test func differentVersionsDoNotCollapse() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let h = Synchronizer.History(fileURL: url)
        h.log(context: "push to dropbox", outcome: .success, sidecar: makeSidecar(1))
        h.log(context: "push to dropbox", outcome: .success, sidecar: makeSidecar(2))
        #expect(h.records.count == 2)
    }

    @Test func interveningEntryBreaksTheRun() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let h = Synchronizer.History(fileURL: url)
        h.log(context: "dropbox poll", outcome: failure)
        h.log(context: "dropbox poll", outcome: failure)
        h.log(context: "save", outcome: .success)
        h.log(context: "dropbox poll", outcome: failure)
        #expect(h.records.map(\.counter) == [2, 1, 1])
    }

    @Test func corruptFileStartsEmpty() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not json".utf8).write(to: url)
        #expect(Synchronizer.History(fileURL: url).records.isEmpty)
    }

    @Test func legacyFormatIsDropped() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"[{"timestamp":0,"device":"Mac","action":"local_edit"}]"#.utf8).write(to: url)
        let h = Synchronizer.History(fileURL: url)
        #expect(h.records.isEmpty)
        h.log(context: "save", outcome: .success)
        #expect(Synchronizer.History(fileURL: url).records.count == 1)
    }

    @Test func clearRemovesEverythingAndPersists() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let h = Synchronizer.History(fileURL: url)
        h.log(context: "save", outcome: .success)
        h.clear()
        #expect(h.records.isEmpty)
        #expect(Synchronizer.History(fileURL: url).records.isEmpty)
    }

    @Test func publisherEmitsOnLog() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let h = Synchronizer.History(fileURL: url)
        let received = Locked<[[Entry]]>([])
        let c = h.publisher.sink { e in received.mutate { $0.append(e) } }
        h.log(context: "save", outcome: .success)
        #expect(received.value.map(\.count) == [0, 1])
        c.cancel()
    }
}

// MARK: - History logging

@Suite("History logging")
struct HistoryLoggingTests {

    typealias Entry = Synchronizer.History.Record

    private func only(_ h: SyncHarness, _ context: String) -> [Entry] {
        h.history.records.filter { $0.context == context }
    }

    @Test func saveWithPushIsOneEntry() async {
        let h = SyncHarness()
        h.sync.save(document: "x")
        #expect(await eventually { !h.history.records.isEmpty })
        await h.settle(.milliseconds(50))
        let e = h.history.records
        #expect(e.count == 1)
        #expect(e.first?.context == "push to Dropbox")
        #expect(e.first?.outcome == .success)
        #expect(e.first?.sidecar?.uid == h.local.storedSidecar.value?.uid)
        #expect(e.first?.sidecar?.device == "test")
    }

    @Test func saveWithFailedPushLogsFailure() async throws {
        let h = SyncHarness()
        h.remote.sendError.value = FakeError(message: "offline")
        h.sync.save(document: "x")
        #expect(await eventually { !h.history.records.isEmpty })
        let e = try #require(h.history.records.first)
        #expect(e.context == "send sidecar & document to dropbox")
        #expect(e.outcome == .failure(message: "offline"))
    }

    @Test func saveWithoutRemoteIsLoggedAsLocal() async {
        let h = SyncHarness(approach: .local)
        h.sync.save(document: "x")
        #expect(await eventually { !h.history.records.isEmpty })
        #expect(h.history.records.map(\.context) == ["local save sidecar & document"])
        #expect(h.history.records.first?.outcome == .success)
    }

    @Test func pullOnRemoteChange() async throws {
        let h = SyncHarness()
        let r = makeSidecar(10)
        h.remote.seed(r, "remote")
        h.remote.tick()
        #expect(await eventually { !only(h, "pull from Dropbox").isEmpty })
        let e = try #require(only(h, "pull from Dropbox").first)
        #expect(e.outcome == .success)
        #expect(e.sidecar == Entry.Version(r))
    }

    @Test func pushOnReadiness() async throws {
        let h = SyncHarness()
        let l = makeSidecar(10)
        h.local.seed(l, "local")
        h.remote.setReady(true)
        #expect(await eventually { !only(h, "push to Dropbox").isEmpty })
        let e = try #require(only(h, "push to Dropbox").first)
        #expect(e.outcome == .success)
        #expect(e.sidecar?.uid == l.uid)
    }

    @Test func pushFailureOnRemoteChange() async throws {
        let h = SyncHarness()
        h.local.seed(makeSidecar(20), "local")
        h.remote.sendError.value = FakeError(message: "quota exceeded")
        h.remote.tick()
        #expect(await eventually { !only(h, "reconcile").isEmpty })
        #expect(try #require(only(h, "reconcile").first).outcome == .failure(message: "quota exceeded"))
    }

    @Test func pullFailureOnRemoteChange() async throws {
        let h = SyncHarness()
        h.local.seed(makeSidecar(10), "keep me")
        h.remote.seed(makeSidecar(20), "remote")
        h.remote.documentError.value = FakeError(message: "network down")
        h.remote.tick()
        #expect(await eventually { !only(h, "reconcile").isEmpty })
        #expect(try #require(only(h, "reconcile").first).outcome == .failure(message: "network down"))
    }

    @Test func repeatedPushFailuresCollapse() async {
        let h = SyncHarness()
        h.local.seed(makeSidecar(20), "local")
        h.remote.sendError.value = FakeError(message: "quota exceeded")
        h.remote.tick()
        #expect(await eventually { h.log.all.filter { $0 == "dropbox.sendFailed" }.count == 1 })
        #expect(await h.remote.tick { (h.history.records.first?.counter ?? 0) >= 2 })
        #expect(h.history.records.count == 1)
    }

    @Test func emptyDocumentSkipIsLogged() async throws {
        let h = SyncHarness()
        h.local.seed(makeSidecar(20), "")
        h.remote.tick()
        #expect(await eventually { !only(h, "push to Dropbox").isEmpty })
        #expect(try #require(only(h, "push to Dropbox").first).outcome == .trivial(reason: "local document is empty"))
    }

    @Test func fetchFailureOnReadiness() async throws {
        let h = SyncHarness()
        h.remote.sidecarError.value = FakeError(message: "unauthorized")
        h.remote.setReady(true)
        #expect(await eventually { !only(h, "get remote sidecar due to provider status change").isEmpty })
        let e = try #require(only(h, "get remote sidecar due to provider status change").first)
        #expect(e.outcome == .failure(message: "unauthorized"))
        #expect(e.sidecar == nil)
    }

    @Test func strayErrorsAreLoggedAndCollapse() async throws {
        let h = SyncHarness()
        h.remote.strayError("dropbox poll", FakeError(message: "timeout"))
        h.remote.strayError("dropbox poll", FakeError(message: "timeout"))
        #expect(await eventually { h.history.records.first?.counter == 2 })
        let e = try #require(h.history.records.first)
        #expect(e.context == "dropbox poll")
        #expect(e.outcome == .failure(message: "timeout"))
    }

    @Test func noOpReconcilesAreLoggedAsCollapsedSkips() async throws {
        let h = SyncHarness()
        // Both missing
        h.remote.tick()
        #expect(await eventually { !only(h, "compare sidecars").isEmpty })
        #expect(try #require(only(h, "compare sidecars").first).noOpReason != nil)
        #expect(try #require(only(h, "compare sidecars").first).sidecar == nil)
        // Same uid, repeated ticks are one row
        let s = makeSidecar(10)
        h.local.seed(s, "same")
        h.remote.seed(s, "same")
        #expect(await h.remote.tick { h.history.records.last?.outcome == .trivial(reason: "same sidecar") })
        let rows = h.history.records.count
        #expect(await h.remote.tick { (h.history.records.last?.counter ?? 0) >= 2 })
        #expect(h.history.records.count == rows)
        let last = h.history.records.last
        #expect(last?.outcome == .trivial(reason: "same sidecar"))
        #expect(last?.sidecar == Entry.Version(s))
        #expect(h.log.mutations().isEmpty)
    }

    @Test func readinessChangesAreNotLogged() async {
        let h = SyncHarness()
        h.remote.setNotReady(FakeError(message: "unreachable"))
        h.remote.setReady(false)
        await h.settle(.milliseconds(800))
        #expect(h.history.records.isEmpty)
    }

    // MARK: Diff (#54)

    @Test func pullStoresDiffFromLocalToRemote() async throws {
        let h = SyncHarness()
        h.local.seed(makeSidecar(10), "a\nb\n")
        h.remote.seed(makeSidecar(20), "a\nc\n")
        h.remote.tick()
        #expect(await eventually { !only(h, "pull from Dropbox").isEmpty })
        let diff = try #require(only(h, "pull from Dropbox").first?.diff)
        #expect(diff.hunks.flatMap(\.lines) == [
            .init(kind: .context, text: "a"),
            .init(kind: .removed, text: "b"),
            .init(kind: .added, text: "c"),
        ])
    }

    @Test func pullIntoEmptyLocalIsAllAdded() async throws {
        let h = SyncHarness()
        h.remote.seed(makeSidecar(20), "a\nb\n")
        h.remote.tick()
        #expect(await eventually { !only(h, "pull from Dropbox").isEmpty })
        let diff = try #require(only(h, "pull from Dropbox").first?.diff)
        #expect(diff.added == 2 && diff.removed == 0)
    }

    @Test func reconcilePushDownloadsRemoteAndStoresDiff() async throws {
        let h = SyncHarness()
        h.local.seed(makeSidecar(20), "a\nnew\n")
        h.remote.seed(makeSidecar(10), "a\nold\n")
        h.remote.tick()
        #expect(await eventually { !only(h, "push to Dropbox").isEmpty })
        let diff = try #require(only(h, "push to Dropbox").first?.diff)
        #expect(diff.hunks.flatMap(\.lines) == [
            .init(kind: .context, text: "a"),
            .init(kind: .removed, text: "old"),
            .init(kind: .added, text: "new"),
        ])
        // The remote document was read before it was replaced
        let ops = h.log.all
        #expect(ops.firstIndex(of: "dropbox.document")! < ops.firstIndex { $0.hasPrefix("send") }!)
    }

    @Test func savePushStoresDiffAgainstRemote() async throws {
        let h = SyncHarness()
        h.remote.seed(makeSidecar(-5_000), "old\n")
        h.sync.save(document: "new\n")
        #expect(await eventually { !only(h, "push to Dropbox").isEmpty })
        let diff = try #require(only(h, "push to Dropbox").first?.diff)
        #expect(diff.added == 1 && diff.removed == 1)
    }

    @Test func pushToEmptyRemoteIsAllAdded() async throws {
        let h = SyncHarness()
        h.local.seed(makeSidecar(20), "a\nb\n")
        h.remote.tick()
        #expect(await eventually { !only(h, "push to Dropbox").isEmpty })
        let diff = try #require(only(h, "push to Dropbox").first?.diff)
        #expect(diff.added == 2 && diff.removed == 0)
    }

    @Test func failedPrePushDownloadStillPushesWithoutDiff() async throws {
        let h = SyncHarness()
        h.local.seed(makeSidecar(20), "local")
        h.remote.seed(makeSidecar(10), "remote")
        h.remote.documentError.value = FakeError(message: "network down")
        h.remote.tick()
        #expect(await eventually { h.remote.storedDocument.value == data("local") })
        #expect(await eventually { !only(h, "push to Dropbox").isEmpty })
        let e = try #require(only(h, "push to Dropbox").first)
        #expect(e.outcome == .success)
        #expect(e.diff == nil)
        #expect(only(h, "reconcile").isEmpty)
    }

    @Test func failuresAndSkipsCarryNoDiff() async {
        let h = SyncHarness()
        h.local.seed(makeSidecar(20), "")
        h.remote.tick()
        #expect(await eventually { !only(h, "push to Dropbox").isEmpty })
        h.local.seed(makeSidecar(30), "x")
        h.remote.sendError.value = FakeError(message: "quota exceeded")
        #expect(await h.remote.tick { !only(h, "reconcile").isEmpty })
        #expect(h.history.records.allSatisfy { $0.diff == nil })
    }

    @Test func clearHistory() async {
        let h = SyncHarness()
        h.sync.save(document: "x")
        #expect(await eventually { !h.history.records.isEmpty })
        await h.sync.clearHistory()
        #expect(h.history.records.isEmpty)
    }

    /// Regression for #56: the clear waits behind in-flight sync work and only returns once it has run.
    @Test func clearHistoryReturnsAfterQueuedWork() async {
        let h = SyncHarness()
        h.sync.save(document: "x")
        #expect(await eventually { !h.history.records.isEmpty })
        let gate = Gate()
        h.remote.documentGate = gate
        // The save's push already read the remote document once, wait for the pull's read
        let reads = h.log.all.filter { $0 == "dropbox.document" }.count
        h.remote.seed(makeSidecar(5_000), "remote")
        h.remote.setReady(true)
        #expect(await eventually { h.log.all.filter { $0 == "dropbox.document" }.count > reads })

        let done = Locked(false)
        let clearing = Task {
            await h.sync.clearHistory()
            done.value = true
        }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!done.value)

        gate.open()
        await clearing.value
        // The pull queued ahead logged first, then the clear wiped it
        #expect(h.history.records.isEmpty)
    }
}

// MARK: - On-premise provider

@Suite("On-premise provider")
struct OnPremiseProviderTests {

    private func makeProvider() async throws -> (Synchronizer.OnPremiseProvider, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("onpremise_\(UUID().uuidString)", isDirectory: true)
        let p = Synchronizer.OnPremiseProvider(directory: dir)
        try await p.prepare()
        return (p, dir)
    }

    /// Regression: `write(html:)` encoded the date as seconds since 1970 while every reader
    /// decodes the default (seconds since 2001), so a read-back sidecar was 31 years in the future
    /// and always won last-writer-wins.
    @Test func writtenSidecarReadsBackUnchanged() async throws {
        let (p, dir) = try await makeProvider()
        defer { try? FileManager.default.removeItem(at: dir) }
        let written = try p.write(html: "<html>1</html>")
        let read = try await p.sidecar()
        #expect(read == written)
        #expect(abs(read.timestamp.timeIntervalSinceNow) < 60)
    }

    /// The file on disk must decode with a plain decoder, as remote providers do after a push.
    @Test func writtenSidecarDecodesWithDefaultDecoder() async throws {
        let (p, dir) = try await makeProvider()
        defer { try? FileManager.default.removeItem(at: dir) }
        let written = try p.write(html: "<html>1</html>")
        let data = try Data(contentsOf: dir.appendingPathComponent(Synchronizer.FileName.sidecar))
        #expect(try JSONDecoder().decode(Sidecar.self, from: data) == written)
    }

    @Test func copiedSidecarReadsBackUnchanged() async throws {
        let (p, dir) = try await makeProvider()
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = makeSidecar()
        try await p.copy(document: data("remote"), sidecar: s)
        #expect(try await p.sidecar() == s)
        #expect(try await p.document() == data("remote"))
    }
}

// MARK: - SyncError

@Suite("SyncError")
struct SyncErrorTests {

    @Test func descriptionDoesNotRecurse() {
        let e: Error = SyncError.fileNotFound("x")
        #expect(e.localizedDescription.contains("fileNotFound"))
        #expect(SyncError.api(FakeError(message: "inner")).localizedDescription == "inner")
    }
}

// MARK: - Retry

@Suite("Manual retry")
struct RetryTests {

    @Test func errorOffersRetryLink() async {
        let h = SyncHarness()
        h.local.seed(makeSidecar(20), "local")
        h.remote.sendError.value = FakeError(message: "offline")
        h.remote.tick()
        #expect(await eventually { h.hasError(containing: "offline") })
        #expect(h.hasError(containing: "Retry"))
    }

    @Test func noRetryLinkWithoutError() async {
        let h = SyncHarness(ready: true)
        await h.settle(.milliseconds(800))
        #expect(!h.hasError(containing: "Retry"))
    }

    @Test func retryRestartsProviderAndPushes() async {
        let h = SyncHarness()
        let l = makeSidecar(20)
        h.local.seed(l, "local")
        h.remote.sendError.value = FakeError(message: "offline")
        h.remote.tick()
        #expect(await eventually { h.hasError(containing: "offline") })

        h.remote.sendError.value = nil
        h.remote.readyOnPrepare.value = true
        h.sync.retry()
        #expect(await eventually { h.remote.storedSidecar.value == l })
        let ops = h.log.all
        #expect(ops.lastIndex(of: "dropbox.pause")! < ops.lastIndex(of: "dropbox.prepare")!)
        #expect(await eventually { h.descriptions.value.last.map { !$0.contains("offline") } ?? false })
    }

    @Test func retryRecoversFromReadinessFailure() async {
        let h = SyncHarness()
        let l = makeSidecar(20)
        h.local.seed(l, "local")
        h.remote.setNotReady(FakeError(message: "unreachable"))
        #expect(await eventually { h.hasError(containing: "unreachable") })
        #expect(h.hasError(containing: "Retry"))

        h.remote.readyOnPrepare.value = true
        h.sync.retry()
        #expect(await eventually { h.remote.storedSidecar.value == l })
    }

    @Test func retryClearsStrayError() async {
        let h = SyncHarness()
        h.remote.strayError("dropbox poll", FakeError(message: "timeout"))
        #expect(await eventually { h.hasError(containing: "timeout") })

        h.sync.retry()
        #expect(await eventually { h.descriptions.value.last.map { !$0.contains("timeout") } ?? false })
    }

    @Test func retryFailureSurfacesError() async {
        let h = SyncHarness()
        h.remote.prepareError.value = FakeError(message: "still down")
        h.sync.retry()
        #expect(await eventually { h.hasError(containing: "retry dropbox") })
        #expect(h.hasError(containing: "still down"))
    }

    @Test func healthyTickClearsStrayError() async {
        let h = SyncHarness()
        h.remote.strayError("dropbox poll", FakeError(message: "timeout"))
        #expect(await eventually { h.hasError(containing: "timeout") })

        h.remote.tick()
        #expect(await eventually { h.descriptions.value.last.map { !$0.contains("timeout") } ?? false })
    }

    @Test func healthyTickClearsRecoveredPushError() async {
        let h = SyncHarness()
        let l = makeSidecar(20)
        h.local.seed(l, "local")
        h.remote.sendError.value = FakeError(message: "offline")
        h.remote.tick()
        #expect(await eventually { h.hasError(containing: "offline") })

        h.remote.sendError.value = nil
        #expect(await h.remote.tick { h.remote.storedSidecar.value == l })
        #expect(await eventually { h.descriptions.value.last.map { !$0.contains("offline") } ?? false })
    }

    @Test func failingTickKeepsError() async {
        let h = SyncHarness()
        h.local.seed(makeSidecar(20), "local")
        h.remote.sendError.value = FakeError(message: "quota exceeded")
        h.remote.tick()
        #expect(await eventually { h.hasError(containing: "quota exceeded") })
        let n = h.descriptions.value.count

        #expect(await h.remote.tick { h.log.all.filter { $0 == "dropbox.sendFailed" }.count >= 2 })
        await h.settle()
        // Never cleared in between, so no flicker
        #expect(h.descriptions.value.dropFirst(n - 1).allSatisfy { $0.contains("quota exceeded") })
    }

    @Test func retryOnLocalIsNoop() async {
        let h = SyncHarness(approach: .local)
        h.sync.retry()
        await h.settle()
        #expect(!h.log.all.contains("dropbox.pause"))
    }
}

// MARK: - Two devices

@Suite("Two devices sharing a remote")
struct TwoDeviceTests {

    // A single FakeRemote is shared, so both synchronizers see the same storage and ticks.
    
    private func device(remote: FakeRemote) -> (Synchronizer, FakeLocal) {
        let local = FakeLocal(log: remote.log)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("h_\(UUID().uuidString).json")
        let s = Synchronizer(approach: .dropbox, remoteProviders: [.dropbox: remote], localProvider: local, history: .init(fileURL: url))
        return (s, local)
    }

    @Test func editOnOneDeviceReachesTheOther() async {
        let remote = FakeRemote(name: "dropbox", log: OpLog())
        let (syncA, localA) = device(remote: remote)
        let (syncB, localB) = device(remote: remote)
        defer { withExtendedLifetime((syncA, syncB)) {} }

        localA.writeOffset.value = 100
        syncA.save(document: "from A")
        #expect(await eventually { remote.storedDocument.value == data("from A") })

        remote.tick()
        #expect(await eventually { localB.html == "from A" })
        #expect(localB.storedSidecar.value == localA.storedSidecar.value)
    }

    @Test func offlineEditPushedAfterReconnectThenOtherPulls() async {
        let remote = FakeRemote(name: "dropbox", log: OpLog())
        let (syncA, localA) = device(remote: remote)
        let (syncB, localB) = device(remote: remote)
        defer { withExtendedLifetime((syncA, syncB)) {} }

        remote.sendError.value = FakeError(message: "offline")
        localA.writeOffset.value = 100
        syncA.save(document: "offline A")
        #expect(await eventually { remote.log.all.contains("dropbox.sendFailed") })

        remote.sendError.value = nil
        // A pushes on a tick, B picks it up on a later one
        #expect(await remote.tick { remote.storedDocument.value == data("offline A") })
        #expect(await remote.tick { localB.html == "offline A" })
    }

    @Test func concurrentEditsLastWriterWins() async {
        let remote = FakeRemote(name: "dropbox", log: OpLog())
        let (syncA, localA) = device(remote: remote)
        let (syncB, localB) = device(remote: remote)
        defer { withExtendedLifetime((syncA, syncB)) {} }

        // Both edit while offline, B's clock is later
        remote.sendError.value = FakeError(message: "offline")
        localA.writeOffset.value = 100
        localB.writeOffset.value = 200
        syncA.save(document: "A")
        syncB.save(document: "B")
        #expect(await eventually { remote.log.all.filter { $0 == "dropbox.sendFailed" }.count == 2 })

        remote.sendError.value = nil
        for _ in 0..<4 {
            remote.tick()
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(100))
        }
        #expect(await eventually { localA.html == "B" && localB.html == "B" })
        #expect(remote.storedDocument.value == data("B"))
    }
}
