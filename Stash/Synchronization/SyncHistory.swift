import Combine
import Foundation

extension Synchronizer {
    /// Local, per-device log of sync operations, never synced. See #43.
    ///
    /// Not thread-safe on its own: every `log` / `clear` runs on the synchronizer's serial `Lane`.
    final class History {
        /// Entries are kept for this long, judged by `lastOccurredAt`.
        static let retention: TimeInterval = 10 * 24 * 60 * 60
        
        /// Chronological, oldest first.
        var records: [Record] { _records.value }
        
        var publisher: AnyPublisher<[Record], Never> { _records.eraseToAnyPublisher() }
        
        private let _records = CurrentValueSubject<[Record], Never>([])
        
        private let fileURL: URL
        
        private let now: () -> Date
        
        init(fileURL: URL? = nil, now: @escaping () -> Date = Date.init) {
            self.now = now
            if let fileURL {
                self.fileURL = fileURL
            } else {
                let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                let dir = support.appendingPathComponent("Stash", isDirectory: true)
                if !FileManager.default.fileExists(atPath: dir.path) {
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                }
                self.fileURL = dir.appendingPathComponent("sync_history.json")
            }
            load()
        }
        
        /// `diff` is for successful transfers only, see `Diff`.
        func log(context: String, outcome: Record.Outcome, sidecar: Sidecar? = nil, diff: Diff? = nil) {
            let at = now()
            let entry = Record(id: UUID(),
                               occurredAt: at,
                               lastOccurredAt: at,
                               counter: 1,
                               context: context,
                               outcome: outcome,
                               sidecar: sidecar.map(Record.Version.init),
                               diff: diff)
            var list = _records.value
            if let last = list.last, last.collapses(entry) {
                list[list.count - 1].counter += 1
                list[list.count - 1].lastOccurredAt = at
            } else {
                list.append(entry)
            }
            commit(list)
        }
        
        func clear() {
            commit([])
        }
        
        private func pruned(_ list: [Record]) -> [Record] {
            let cutoff = now().addingTimeInterval(-Self.retention)
            return list.filter { $0.lastOccurredAt >= cutoff }
        }
        
        private func commit(_ list: [Record]) {
            let list = pruned(list)
            _records.send(list)
            save(list)
        }
        
        private func load() {
            guard let data = try? Data(contentsOf: fileURL) else { return }
            // An old or corrupt file is dropped, no migration
            let list = (try? JSONDecoder().decode([Record].self, from: data)) ?? []
            commit(list)
        }
        
        private func save(_ list: [Record]) {
            guard let data = try? JSONEncoder().encode(list) else { return }
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

extension Synchronizer.History {
    struct Record: Codable, Equatable, Identifiable {
        enum Outcome: Codable, Equatable {
            case success
            case trivial(reason: String)
            /// `message` is the error's `localizedDescription`, the record's `context` is the tag it was reported with
            case failure(message: String)
            
            var failed: Bool {
                if case .failure = self { return true }
                return false
            }
        }
        
        /// Snapshot of the document version that was moved
        struct Version: Codable, Equatable {
            let uid: UUID
            /// Edit time
            let timestamp: Date
            /// Device that made the edit
            let device: String
            
            init(_ sidecar: Sidecar) {
                uid = sidecar.uid
                timestamp = sidecar.timestamp
                device = sidecar.device
            }
            
            private enum CodingKeys: String, CodingKey {
                case uid, timestamp, device
            }
            
            /// Repairs versions logged with a mis-encoded sidecar date, see `Date.repairingLegacyEncoding`
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                uid = try c.decode(UUID.self, forKey: .uid)
                timestamp = Date.repairingLegacyEncoding(try c.decode(Date.self, forKey: .timestamp))
                device = try c.decode(String.self, forKey: .device)
            }
        }
        
        let id: UUID
        /// When the operation ran on this Mac
        let occurredAt: Date
        /// When the latest entry of a collapsed run ran, equal to `occurredAt` otherwise
        var lastOccurredAt: Date
        /// Number of collapsed identical entries, 1 for a single operation
        var counter: Int
        let context: String
        let outcome: Outcome
        /// Latest sidecar
        let sidecar: Version?
        /// What a successful push or pull changed in the replaced document, nil when not available
        /// (other entries, the replaced side couldn't be read, or logged before #54)
        var diff: Diff? = nil
        
        /// Whether `other` repeats this entry, so they collapse into one row: same context and outcome,
        /// and for skips also the same sidecar version. Successes never collapse, each transfer keeps its diff.
        func collapses(_ other: Record) -> Bool {
            guard outcome != .success, context == other.context, outcome == other.outcome else { return false }
            // Failures are reported without a sidecar, a repeated skip must be about the same version
            return outcome.failed || sidecar == other.sidecar
        }
    }
}
