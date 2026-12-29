//
//  SyncHistoryView.swift
//  Stash
//

import SwiftUI

/// Timeline of sync operations on this Mac, newest first. See #43.
struct HistoryTimeline: View {
    @ObservedObject var viewModel: HistoryViewModel

    @State private var confirmingClear = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if viewModel.visibleRecords.isEmpty {
                ContentUnavailableView(viewModel.failuresOnly ? "No Failures" : "No History Yet",
                                       systemImage: "clock.arrow.circlepath")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(viewModel.visibleRecords) {
                    TableColumn("Context") { _Context(record: $0) }
                        .width(min: 160, ideal: 220)
                    
                    TableColumn("Extra Info") { _ExtraInfo(record: $0) }
                        .width(min: 120, ideal: 240)

                    TableColumn("Repeat Times") { _Counter(record: $0) }
                        .width(min: 50, ideal: 80, max: 100)

                    TableColumn("Latest Timestamp") { _Timestamp(record: $0) }
                        .width(min: 140, ideal: 170)

                    TableColumn("Version") { _Version(record: $0) }
                        .width(min: 70, ideal: 80, max: 120)

                    TableColumn("Device") { _Device(record: $0) }
                        .width(min: 80, ideal: 120)
                }
            }
        }
        .frame(minWidth: 860, minHeight: 360)
        .alert("Sure to Clear Sync History?", isPresented: $confirmingClear) {
            Button("Cancel", role: .cancel) { }
            Button("Confirm", role: .destructive) {
                Task { await viewModel.clear() }
            }
        } message: {
            Text("Sync history on this Mac will be removed. Your bookmarks remain intact.")
        }
    }

    private var toolbar: some View {
        HStack {
            Toggle("Failures Only", isOn: $viewModel.failuresOnly)
                .toggleStyle(.checkbox)
            Spacer()
            if viewModel.clearing {
                ProgressView()
                    .controlSize(.small)
                    .help("Clearing History…")
            }
            Button("Clear") {
                confirmingClear = true
            }
            .disabled(viewModel.clearing || viewModel.records.isEmpty)
            Text("Kept for 10 Days")
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// Absolute date/time; hover shows the first occurrence of a collapsed run.
private struct _Timestamp: View {
    let record: Synchronizer.History.Record

    var body: some View {
        Text(record.lastOccurredAt.formatted(date: .abbreviated, time: .standard))
            .monospacedDigit()
            .help(record.counter > 1
                  ? "First: \(record.occurredAt.formatted(date: .abbreviated, time: .standard))"
                  : "")
    }
}

/// "×N" badge for collapsed runs, red for failures, empty for a single operation.
private struct _Counter: View {
    let record: Synchronizer.History.Record

    var body: some View {
        if record.counter > 1 {
            let tint = record.outcome.failed ? Color.red : Color.secondary
            Text("×\(record.counter)")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(record.outcome.failed ? Color.red : Color.primary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(tint.opacity(0.15)))
        }
    }
}

/// Outcome-prefixed context.
private struct _Context: View {
    let record: Synchronizer.History.Record

    var body: some View {
        Text(record.title)
            .foregroundStyle(record.outcome.failed ? Color.red : Color.primary)
            .lineLimit(1)
            .help(record.context)
    }
}

/// Failure message, no-op reason or, for a transfer, its diff size opening the diff; the row grows to fit.
private struct _ExtraInfo: View {
    let record: Synchronizer.History.Record

    @State private var showingDiff = false

    var body: some View {
        if let diff = record.diff, let summary = record.diffSummary {
            // Nothing to open for "No changes" / "Diff too large"
            if diff.isEmpty || diff.tooLarge {
                Text(summary)
                    .foregroundStyle(.secondary)
            } else {
                Button(summary) { showingDiff = true }
                    .buttonStyle(.link)
                    .monospacedDigit()
                    .help("Show what this transfer changed")
                    .popover(isPresented: $showingDiff, arrowEdge: .trailing) {
                        HistoryDiffView(diff: diff)
                    }
            }
        } else {
            _Detail(record: record)
        }
    }
}

private struct _Detail: View {
    let record: Synchronizer.History.Record

    var body: some View {
        Text(record.detail ?? "-")
            .foregroundStyle(record.outcome.failed ? Color.red : Color.secondary)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}

private struct _Version: View {
    let record: Synchronizer.History.Record

    var body: some View {
        Text(record.sidecar.map { String($0.uid.uuidString.prefix(8)) } ?? "—")
            .font(.callout.monospaced())
            .foregroundStyle(record.sidecar == nil ? Color.secondary : Color.primary)
            .help(record.sidecar.map { "\($0.uid.uuidString)\nEdited at \($0.timestamp.formatted(date: .abbreviated, time: .standard))" } ?? "")
    }
}

private struct _Device: View {
    let record: Synchronizer.History.Record

    var body: some View {
        Text(record.sidecar?.device ?? "—")
            .foregroundStyle(record.sidecar == nil ? Color.secondary : Color.primary)
            .lineLimit(1)
            .help(record.sidecar?.device ?? "")
    }
}
