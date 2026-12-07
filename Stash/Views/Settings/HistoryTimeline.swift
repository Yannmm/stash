//
//  SyncHistoryView.swift
//  Stash
//

import SwiftUI

/// Timeline of sync operations on this Mac, newest first. See #43.
struct HistoryTimeline: View {
    @ObservedObject var viewModel: HistoryViewModel

    @State private var confirmingClear = false

    @State private var expanded = Set<UUID>()

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if viewModel.visibleRecords.isEmpty {
                ContentUnavailableView(viewModel.failuresOnly ? "No Failures" : "No Sync Activity Yet",
                                       systemImage: "clock.arrow.circlepath")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(viewModel.visibleRecords) { entry in
                    _Row(entry: entry, isExpanded: Binding(
                        get: { expanded.contains(entry.id) },
                        set: { if $0 { expanded.insert(entry.id) } else { expanded.remove(entry.id) } }
                    ))
                }
                .listStyle(.inset)
            }
        }
        .frame(minWidth: 480, minHeight: 360)
        .alert("Sure to Clear Sync History?", isPresented: $confirmingClear) {
            Button("Cancel", role: .cancel) { }
            Button("Confirm", role: .destructive) {
                viewModel.clear()
            }
        } message: {
            Text("Sync history on this Mac will be removed. Your bookmarks remain intact.")
        }
    }

    private var toolbar: some View {
        HStack {
            Toggle("Failures only", isOn: $viewModel.failuresOnly)
                .toggleStyle(.checkbox)
            Spacer()
            Text("Kept for 10 days")
                .foregroundStyle(.secondary)
                .font(.caption)
            Button("Clear History…") {
                confirmingClear = true
            }
            .disabled(viewModel.records.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct _Row: View {
    let entry: Synchronizer.History.Record

    @Binding var isExpanded: Bool

    private var failed: Bool { entry.outcome.failed }

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            details
                .padding(.vertical, 4)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: entry.symbol)
                    .foregroundStyle(failed ? Color.red : Color.secondary)
                    .frame(width: 20)
                Text(entry.title)
                    .foregroundStyle(failed ? Color.red : Color.primary)
                    .lineLimit(1)
                if entry.counter > 1 {
                    Text("×\(entry.counter)")
                        .font(.caption)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.red.opacity(0.15)))
                }
                Spacer()
                Text(entry.trigger.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                RelativeTime(date: entry.lastOccurredAt)
                    .frame(minWidth: 80, alignment: .trailing)
            }
        }
    }

    @ViewBuilder
    private var details: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            if let message = entry.failureMessage {
                detail("Error", message)
            }
            if entry.counter > 1 {
                detail("Occurrences", "\(entry.counter), \(entry.occurredAt.formatted(date: .abbreviated, time: .standard)) – \(entry.lastOccurredAt.formatted(date: .abbreviated, time: .standard))")
            }
            if let version = entry.sidecar {
                detail("Version", String(version.uid.uuidString.prefix(8)))
                detail("Edited on", version.device)
                detail("Edited at", version.timestamp.formatted(date: .abbreviated, time: .standard))
            }
            detail("Provider", entry.provider.description)
        }
        .font(.callout)
        .textSelection(.enabled)
    }

    private func detail(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            Text(value)
        }
    }
}

/// Relative time, e.g. "2 min ago", absolute on hover.
struct RelativeTime: View {
    let date: Date

    private static let formatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Text(Self.string(for: date, relativeTo: context.date))
                .font(.caption)
                .foregroundStyle(.secondary)
                .help(date.formatted(date: .abbreviated, time: .standard))
        }
    }

    static func string(for date: Date, relativeTo now: Date) -> String {
        now.timeIntervalSince(date) < 60 ? "just now" : formatter.localizedString(for: date, relativeTo: now)
    }
}
