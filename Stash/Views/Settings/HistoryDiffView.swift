//
//  HistoryDiffView.swift
//  Stash
//

import SwiftUI

/// Unified diff of a sync transfer: old and new line-number gutters, removed lines red, added green. See #54.
struct HistoryDiffView: View {
    let diff: Synchronizer.History.Diff

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(diff.hunks.enumerated()), id: \.offset) { _, hunk in
                    _HunkHeader(hunk: hunk)
                    ForEach(Array(numbered(hunk).enumerated()), id: \.offset) { _, row in
                        _Row(line: row.line, old: row.old, new: row.new)
                    }
                }
                if diff.omitted > 0 {
                    Text("… \(diff.omitted) more lines not shown")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(8)
                }
            }
            .font(.system(.callout, design: .monospaced))
            .textSelection(.enabled)
        }
        .frame(width: 600, height: 500)
    }

    /// Pairs each line with its old/new line number, nil on the side it doesn't exist.
    private func numbered(_ hunk: Synchronizer.History.Hunk) -> [(line: Synchronizer.History.Line, old: Int?, new: Int?)] {
        var old = hunk.oldStart, new = hunk.newStart
        return hunk.lines.map { line in
            switch line.kind {
            case .context:
                defer { old += 1; new += 1 }
                return (line, old, new)
            case .removed:
                defer { old += 1 }
                return (line, old, nil)
            case .added:
                defer { new += 1 }
                return (line, nil, new)
            }
        }
    }
}

private struct _HunkHeader: View {
    let hunk: Synchronizer.History.Hunk

    var body: some View {
        Text("@@ -\(hunk.oldStart),\(hunk.oldCount) +\(hunk.newStart),\(hunk.newCount) @@")
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.08))
    }
}

private struct _Row: View {
    let line: Synchronizer.History.Line
    let old: Int?
    let new: Int?

    var body: some View {
        HStack(spacing: 0) {
            _Gutter(number: old)
            _Gutter(number: new)
            Text(marker)
                .frame(width: 16)
                .foregroundStyle(tint ?? .secondary)
            Text(line.text)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.trailing, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.map { $0.opacity(0.15) } ?? Color.clear)
    }

    private var marker: String {
        switch line.kind {
        case .context: return " "
        case .added: return "+"
        case .removed: return "−"
        }
    }

    private var tint: Color? {
        switch line.kind {
        case .context: return nil
        case .added: return .green
        case .removed: return .red
        }
    }
}

private struct _Gutter: View {
    let number: Int?

    var body: some View {
        Text(number.map(String.init) ?? "")
            .foregroundStyle(.tertiary)
            .frame(width: 44, alignment: .trailing)
            .padding(.trailing, 6)
    }
}
