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
    /// One-line description built from `context`, e.g. "Pull from Dropbox" or "Push to Dropbox failed".
    var title: String {
        let base = context.isEmpty ? "Sync" : context.prefix(1).uppercased() + context.dropFirst()
        switch outcome {
        case .success: return base
        case .failure: return "failure - \(base)"
        case .skip: return "skip - \(base)"
        }
    }

    var symbol: String {
        switch outcome {
        case .success: return "checkmark.circle"
        case .failure: return "exclamationmark.triangle"
        case .skip: return "minus.circle"
        }
    }

    /// The error's `localizedDescription`, nil unless failed.
    var failureMessage: String? {
        guard case .failure(let message) = outcome else { return nil }
        return message
    }

    /// Why the operation was skipped, nil unless skipped.
    var skipReason: String? {
        guard case .skip(let reason) = outcome else { return nil }
        return reason
    }
}
