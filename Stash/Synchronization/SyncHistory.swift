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
        
        func log(kind: Record.Kind, trigger: Record.Trigger, provider: Option, outcome: Record.Outcome, sidecar: Sidecar? = nil) {
            let at = now()
            let entry = Record(id: UUID(),
                               occurredAt: at,
                               lastOccurredAt: at,
                               counter: 1,
                               kind: kind,
                               trigger: trigger,
                               provider: provider,
                               outcome: outcome,
                               sidecar: sidecar.map(Record.Version.init))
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
        enum Kind: String, Codable, CaseIterable {
            case save, push, pull, fetch
        }
        
        enum Trigger: String, Codable, CaseIterable {
            /// A local edit
            case save
            /// The provider became ready, including a manual retry
            case readiness
            /// A poll tick or monitor event from the remote
            case remoteChange
        }
        
        enum SkipReason: String, Codable {
            case emptyDocument
        }
        
        enum Outcome: Codable, Equatable {
            case success
            case skip(reason: SkipReason)
            /// `context` is the tag reported along with the error, `message` its `localizedDescription`
            case failure(context: String, message: String)
            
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
        }
        
        let id: UUID
        /// When the operation ran on this Mac
        let occurredAt: Date
        /// When the latest failure of a collapsed run ran, equal to `occurredAt` otherwise
        var lastOccurredAt: Date
        /// Number of collapsed identical failures, 1 for a single operation
        var counter: Int
        let kind: Kind
        let trigger: Trigger
        let provider: Synchronizer.Option
        let outcome: Outcome
        let sidecar: Version?
        
        /// Whether `other` repeats this failure, so they collapse into one row.
        func collapses(_ other: Record) -> Bool {
            guard case .failure(_, let m1) = outcome, case .failure(_, let m2) = other.outcome else { return false }
            return kind == other.kind && trigger == other.trigger && provider == other.provider && m1 == m2
        }
    }
}
