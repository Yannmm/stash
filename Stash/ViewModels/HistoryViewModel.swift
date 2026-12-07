//
//  HistoryViewModel.swift
//  Stash
//

import Combine
import Foundation

/// Sync history for the Sync History window and the Settings summary line, newest first.
final class HistoryViewModel: ObservableObject {
    typealias Record = Synchronizer.History.Record

    @Published private(set) var records: [Record] = []

    @Published var failuresOnly = false

    private let onClear: () -> Void

    private var cancellables = Set<AnyCancellable>()

    init(history: AnyPublisher<[Record], Never>, onClear: @escaping () -> Void) {
        self.onClear = onClear
        history
            .map { Array($0.reversed()) }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.records = $0 }
            .store(in: &cancellables)
    }

    var latest: Record? { records.first }

    var visibleRecords: [Record] {
        failuresOnly ? records.filter { $0.outcome.failed } : records
    }

    func clear() {
        onClear()
    }
}

// MARK: - Presentation

extension Synchronizer.History.Record {
    /// One-line description, e.g. "Pulled from Dropbox" or "Push to Dropbox failed".
    var title: String {
        let name = provider.description
        switch (kind, outcome) {
        case (.save, .success):
            return provider == .local ? "Saved locally" : "Saved and pushed to \(name)"
        case (.save, .failure):
            return provider == .local ? "Save failed" : "Saved locally, push to \(name) failed"
        case (.push, .success): return "Pushed to \(name)"
        case (.pull, .success): return "Pulled from \(name)"
        case (.push, .failure): return "Push to \(name) failed"
        case (.pull, .failure): return "Pull from \(name) failed"
        case (.fetch, .failure): return "Fetch from \(name) failed"
        case (.fetch, .success): return "Fetched from \(name)"
        case (.push, .skip): return "Push to \(name) skipped, empty document"
        case (.pull, .skip): return "Pull from \(name) skipped, empty document"
        case (_, .skip): return "\(kind.rawValue.capitalized) skipped, empty document"
        }
    }

    var symbol: String {
        switch kind {
        case .save: return "square.and.pencil"
        case .push: return "icloud.and.arrow.up"
        case .pull: return "icloud.and.arrow.down"
        case .fetch: return "arrow.triangle.2.circlepath.icloud"
        }
    }

    var failureMessage: String? {
        if case .failure(let context, let message) = outcome { return "\(context): \(message)" }
        return nil
    }
}

extension Synchronizer.History.Record.Trigger {
    var description: String {
        switch self {
        case .save: return "Local edit"
        case .readiness: return "Provider ready"
        case .remoteChange: return "Remote check"
        }
    }
}
