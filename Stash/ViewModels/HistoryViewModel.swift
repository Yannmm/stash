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

    /// True from `clear()` until the clear has run, which can wait behind queued sync work. See #56.
    @Published private(set) var clearing = false

    private let onClear: () async -> Void

    private var cancellables = Set<AnyCancellable>()

    init(history: AnyPublisher<[Record], Never>, onClear: @escaping () async -> Void) {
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

    /// Ignored while a clear is already pending.
    @MainActor
    func clear() async {
        guard !clearing else { return }
        clearing = true
        await onClear()
        clearing = false
    }
}

// MARK: - Presentation

extension Synchronizer.History.Record {
    /// One-line description built from `context`, prefixed with an outcome emoji, e.g. "✅ - pull from Dropbox".
    var title: String {
        let base = context.isEmpty ? "sync" : context
        switch outcome {
        case .success: return "✅ - \(base)"
        case .failure: return "❌ - \(base)"
        case .trivial: return "👀 - \(base)"
        }
    }

    var symbol: String {
        switch outcome {
        case .success: return "checkmark.circle"
        case .failure: return "exclamationmark.triangle"
        case .trivial: return "minus.circle"
        }
    }

    /// The error's `localizedDescription`, nil unless failed.
    var failureMessage: String? {
        guard case .failure(let message) = outcome else { return nil }
        return message
    }

    /// Why the operation was skipped, nil unless skipped.
    var noOpReason: String? {
        guard case .trivial(let reason) = outcome else { return nil }
        return reason
    }

    /// Failure message or no-op reason, nil for a plain success.
    var detail: String? { failureMessage ?? noOpReason }

    /// Size of the transfer's diff, e.g. "+3 −1", nil when the record has none. See #54.
    var diffSummary: String? {
        guard let diff else { return nil }
        if diff.tooLarge { return "Diff too large" }
        if diff.isEmpty { return "No changes" }
        let size = "+\(diff.added) −\(diff.removed)"
        return diff.truncated ? "\(size), truncated" : size
    }
}
