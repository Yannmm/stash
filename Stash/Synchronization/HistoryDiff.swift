import Foundation

extension Synchronizer.History {
    /// Line diff between the document a transfer replaced (old) and the one it brought in (new), as
    /// unified-diff hunks with 3 context lines. Display only. See #54.
    struct Diff: Codable, Equatable {
        let hunks: [Hunk]
        /// True totals, also counting lines dropped by the size cap
        let added: Int
        let removed: Int
        /// Lines left out of `hunks` by the size cap
        let omitted: Int
        /// The documents were too long to diff, nothing else is set
        let tooLarge: Bool
        /// No textual change, the transfer moved an identical document
        var isEmpty: Bool { !tooLarge && added == 0 && removed == 0 }

        /// Some lines were dropped by the size cap
        var truncated: Bool { omitted > 0 }

        static let contextLines = 3
        /// Above this many lines in both documents together the diff is skipped, Myers is quadratic in edits
        static let maxLines = 20_000
        /// Cap on stored line text, the history file is rewritten on every log
        static let maxBytes = 256 * 1024

        static func make(old: String, new: String) -> Diff {
            let a = lines(old), b = lines(new)
            guard a.count + b.count <= maxLines else {
                return Diff(hunks: [], added: 0, removed: 0, omitted: 0, tooLarge: true)
            }
            let script = editScript(a, b)
            let added = script.filter { $0.kind == .added }.count
            let removed = script.filter { $0.kind == .removed }.count
            let (hunks, omitted) = capped(group(script))
            return Diff(hunks: hunks, added: added, removed: removed, omitted: omitted, tooLarge: false)
        }

        private static func lines(_ s: String) -> [String] {
            guard !s.isEmpty else { return [] }
            // "\r\n" is one Character in Swift, so it is a separator of its own
            let isBreak: (Character) -> Bool = { $0 == "\n" || $0 == "\r\n" }
            var parts = s.split(omittingEmptySubsequences: false, whereSeparator: isBreak).map(String.init)
            // A trailing newline ends the last line, it doesn't start an empty one
            if let last = s.last, isBreak(last) { parts.removeLast() }
            return parts
        }

        /// One step of the edit script, with the 1-based line numbers it sits at on each side
        private struct Step {
            let kind: Line.Kind
            let text: String
            let old: Int
            let new: Int
        }

        private static func editScript(_ a: [String], _ b: [String]) -> [Step] {
            let diff = b.difference(from: a)
            var removals = Set<Int>(), insertions = Set<Int>()
            for change in diff {
                switch change {
                case .remove(let offset, _, _): removals.insert(offset)
                case .insert(let offset, _, _): insertions.insert(offset)
                }
            }
            var steps: [Step] = []
            var i = 0, j = 0
            while i < a.count || j < b.count {
                if i < a.count, removals.contains(i) {
                    steps.append(Step(kind: .removed, text: a[i], old: i + 1, new: j + 1))
                    i += 1
                } else if j < b.count, insertions.contains(j) {
                    steps.append(Step(kind: .added, text: b[j], old: i + 1, new: j + 1))
                    j += 1
                } else {
                    steps.append(Step(kind: .context, text: a[i], old: i + 1, new: j + 1))
                    i += 1
                    j += 1
                }
            }
            return steps
        }

        /// Groups changes into hunks, each with up to `contextLines` unchanged lines around it; hunks whose
        /// context would touch or overlap are merged, like `diff -U3`.
        private static func group(_ steps: [Step]) -> [Hunk] {
            let changed = steps.indices.filter { steps[$0].kind != .context }
            guard let first = changed.first else { return [] }
            var ranges: [ClosedRange<Int>] = []
            var start = first, end = first
            for idx in changed.dropFirst() {
                if idx - end <= 2 * contextLines + 1 {
                    end = idx
                } else {
                    ranges.append(start...end)
                    start = idx
                    end = idx
                }
            }
            ranges.append(start...end)
            return ranges.map { r in
                let lo = max(0, r.lowerBound - contextLines)
                let hi = min(steps.count - 1, r.upperBound + contextLines)
                let slice = steps[lo...hi]
                return Hunk(oldStart: slice.first!.old,
                            newStart: slice.first!.new,
                            lines: slice.map { Line(kind: $0.kind, text: $0.text) })
            }
        }

        /// Keeps whole lines until their text reaches `maxBytes`, returns how many were dropped.
        private static func capped(_ hunks: [Hunk]) -> ([Hunk], Int) {
            var budget = maxBytes
            var kept: [Hunk] = []
            var omitted = 0
            for hunk in hunks {
                guard budget > 0 else {
                    omitted += hunk.lines.count
                    continue
                }
                var lines: [Line] = []
                for line in hunk.lines {
                    let size = line.text.utf8.count + 1
                    if budget >= size {
                        lines.append(line)
                        budget -= size
                    } else {
                        budget = 0
                        omitted += 1
                    }
                }
                if !lines.isEmpty {
                    kept.append(Hunk(oldStart: hunk.oldStart, newStart: hunk.newStart, lines: lines))
                }
            }
            return (kept, omitted)
        }
    }

    struct Hunk: Codable, Equatable {
        /// 1-based line in the old document where the hunk starts
        let oldStart: Int
        /// 1-based line in the new document where the hunk starts
        let newStart: Int
        let lines: [Line]

        var oldCount: Int { lines.filter { $0.kind != .added }.count }
        var newCount: Int { lines.filter { $0.kind != .removed }.count }

        /// `@@ -a,b +c,d @@`. A side with no lines names the line before the hunk, like git (`-0,0` for an empty old side).
        var header: String {
            let a = oldCount == 0 ? oldStart - 1 : oldStart
            let c = newCount == 0 ? newStart - 1 : newStart
            return "@@ -\(a),\(oldCount) +\(c),\(newCount) @@"
        }
    }

    struct Line: Codable, Equatable {
        enum Kind: String, Codable { case context, added, removed }
        let kind: Kind
        let text: String
    }
}
