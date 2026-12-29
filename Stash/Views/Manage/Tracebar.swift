//
//  Tracebar.swift
//  Stash
//
//  Created by Rayman Yan on 2026/12/2.
//

import SwiftUI

extension ManageView.Workbench {
    /// Finder-style path strip pinned below the list.
    /// Long paths drop middle segments behind "…" (`Root › … › Docs › Spec`), keeping the root and the tail.
    struct TraceBar: View {
        let segments: [WorkbenchViewModel.TraceSegment]
        let onSelect: (WorkbenchViewModel.TraceSegment) -> Void

        var body: some View {
            ViewThatFits(in: .horizontal) {
                // Full path first, then hide 1, 2, … middle segments.
                ForEach(0..<max(segments.count - 1, 1), id: \.self) { hidden in
                    line(hiding: hidden)
                }
                // Last resort: root › … › item, with the item's name truncated.
                line(hiding: max(segments.count - 2, 0), truncateLast: true)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 22, maxHeight: 22, alignment: .leading)
            .clipped()
        }

        /// Path with `hidden` segments after the root replaced by a single "…".
        private func line(hiding hidden: Int, truncateLast: Bool = false) -> some View {
            let visible: [WorkbenchViewModel.TraceSegment?] = hidden > 0
                ? [segments.first] + [nil] + Array(segments.dropFirst(1 + hidden))
                : segments
            return HStack(spacing: 4) {
                ForEach(Array(visible.enumerated()), id: \.offset) { index, segment in
                    if index > 0 {
//                        Text("›").foregroundStyle(.tertiary)
                        Image(systemName: "arrowtriangle.forward.fill")
                            .resizable()
                            .foregroundStyle(.tertiary)
                            .frame(width: 8, height: 8)
                            .padding(.horizontal, 4)
                    }
                    if let segment {
                        let isLast = index == visible.count - 1
                        item(segment, clickable: segment.container && !isLast)
                            .fixedSize(horizontal: !(truncateLast && isLast), vertical: false)
                    } else {
                        Text("…").fixedSize()
                    }
                }
            }
            .lineLimit(1)
        }

        @ViewBuilder
        private func item(_ segment: WorkbenchViewModel.TraceSegment, clickable: Bool) -> some View {
            let label = HStack(spacing: 3) {
                ViewHelper.icon(segment.icon, side: 12)
                if let title = segment.title {
                    Text(title).truncationMode(.middle)
                }
            }
            if clickable {
                label
                    .contentShape(Rectangle())
                    .onTapGesture { onSelect(segment) }
                    .help("Go to \"\(segment.hint)\"")
            } else {
                label
            }
        }
    }
}
