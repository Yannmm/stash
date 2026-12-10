//
//  xxx.swift
//  Stash
//
//  Created by Rayman on 2026/1/12.
//

import Combine
import Foundation
import SwiftUI
import AppKit

class WorkbenchViewModel: ObservableObject, CascadeJudge {
    @Published var search = ""

    @Published var hierarchy: Hierarchy = .descendant
    @Published private(set) var rows: [Row] = []
    @Published var hashtagFilter: String? {
        didSet {
            if let f = hashtagFilter, f.count > 0 {
                hierarchy = .descendant
            }
        }
    }
    var hashtags: [String] {
        let set = Set(housekeeper.storedEntries
            .map({ $0.hashtags })
            .compactMap({ $0 })
            .flatMap({ $0 }))
            .sorted()
        return Array(set)
    }
    @Published private var overrides: [UUID: Bool] = [:]
    @Published var error: Error?
    @Published private(set) var selectedGroup: Group?
    /// Rows selected in the workbench (not the sidebar group selection).
    @Published var selection = WorkbenchSelection()
    /// Ids awaiting delete confirmation.
    @Published var pendingDeletion: [UUID]?
    /// Bookmark ids awaiting "open many" confirmation.
    @Published var pendingOpen: [UUID]?
    /// Create editor being shown (toolbar "Add", ⌘N / ⇧⌘N, empty-list menu).
    @Published var creating: CreateRequest?
    /// Just-created entry to select once `rows` reflects it, if it is visible then (#20).
    private var pendingReveal: UUID?
    
    /// Opening more bookmarks than this at once asks for confirmation.
    static let openConfirmationThreshold = 10
    
    private var _cancellables = Set<AnyCancellable>()
    fileprivate var indentColorStorage = [Color]()
    
    var entries: [any Entry] { housekeeper.storedEntries }
    
    func update(_ entries: [any Entry]) {
        housekeeper.storedEntries = entries
        do {
            try housekeeper.save()
        } catch {
            self.error = error
        }
    }
    
    let housekeeper: Housekeeper
    let wrapper: GroupSelectionWrapper
    
    init(housekeeper: Housekeeper, wrapper: GroupSelectionWrapper) {
        self.wrapper = wrapper
        self.housekeeper = housekeeper
        _bind()
    }

    func toggle(_ id: UUID) {
        let flag = (hierarchy == .descendant)
        let current = overrides[id] ?? flag
        overrides[id] = !current
    }
    
    private func _bind() {
        // Search handed over from the search panel: apply its scope, then the text.
        wrapper.$pendingSearch
            .compactMap({ $0 })
            .receive(on: DispatchQueue.main)
            .sink(receiveValue: { [weak self] pending in
                guard let self else { return }
                self.wrapper.pendingSearch = nil
                self.wrapper.selection = pending.groupId
                self.wrapper.reveal = pending.groupId
                self.hashtagFilter = nil
                // Match the search panel: it searches all entries at root, but only direct children inside a group.
                self.hierarchy = pending.groupId == nil ? .descendant : .child
                self.search = pending.text
            })
            .store(in: &_cancellables)

        wrapper.$selection
            .map({ id in self.housekeeper.storedEntries.first(where: { $0.id == id }) as? Group })
            .receive(on: DispatchQueue.main)
            .sink(receiveValue: { [weak self] in
                self?.selectedGroup = $0
                self?.overrides = [:]
                self?.selection.clear()
            })
            .store(in: &_cancellables)

        Publishers.CombineLatest4(
            wrapper.$selection,
            housekeeper.$storedEntries,
            $hierarchy.removeDuplicates(),
            Publishers.CombineLatest3($search.map({ $0.trim() }).removeDuplicates(), $hashtagFilter, $overrides)
        )
        .map { [unowned self] a, b, c, d in
            let among = b.first(where: { $0.id == a })?.children(among: b) ?? b
            
            let query = d.0
            let hashtag = d.1
            let active = query.count > 0 ? [UUID: Bool]() : d.2
            let excluding: Set<UUID>
            switch c {
            case .child:
                let allGroupIds = Set(among.compactMap { $0 as? Group }.map(\.id))
                let expanded = Set(active.filter { $0.value }.map(\.key))
                excluding = allGroupIds.subtracting(expanded)
            case .descendant:
                excluding = Set(active.filter { !$0.value }.map(\.key))
            }
            let result = self.heirs(among, a, excluding)
                .map {
                    let tags = $0.hashtags ?? []
                    if let htf = hashtag,
                       htf.count > 0,
                       !tags.contains(htf) {
                        return Optional<Row>.none
                    }
                    let info = _info(query, $0, b, c, active)
                    if query.count > 0 {
                        guard
                            $0.name.range(of: query, options: .caseInsensitive) != nil ||
                                ($0.hashtags ?? []).contains(where: { $0.range(of: query, options: .caseInsensitive) != nil }) ||
                                info.3
                        else {
                            return Optional<Row>.none
                        }
                    }

                    return Row(id: $0.id,
                               icon: info.5,
                               title: $0.name,
                               description: info.0,
                               trail: trail(query, $0, b, a),
                               tags: Array(tags),
                               expanded: info.2,
                               expandable: $0.container,
                               extra: info.1,
                               actionable: $0 is Actionable,
                               copyable: ($0 as? Actionable)?.copyable == true,
                               entryType: info.4)
                }
                .compactMap({ $0 })
            return (result, b)
        }
        .receive(on: DispatchQueue.main)
        .sink(receiveValue: { [weak self] rows, entries in
            guard let self else { return }
            self.rows = rows
            // Search / tag filter / collapse / sync: keep only the selected rows still visible.
            var pruned = self.selection
            pruned.prune(to: rows.map(\.id))
            if pruned != self.selection { self.selection = pruned }
            self._reveal(rows: rows, entries: entries)
        })
        .store(in: &_cancellables)

        $hierarchy
            .removeDuplicates()
            .sink(receiveValue: { [weak self] _ in
                self?.indentColorStorage = []
                self?.overrides = [:]
                self?.selection.clear()
            })
            .store(in: &_cancellables)
    }
    
    /// Search text or a hashtag filter hides rows. Reordering is refused then: visible neighbours may not be real neighbours.
    var filtering: Bool {
        !search.trim().isEmpty || !(hashtagFilter ?? "").isEmpty
    }

    var rowIds: [UUID] { rows.map(\.id) }
    
    /// Selected ids in visible order.
    var selectedIds: [UUID] { selection.ordered(in: rowIds) }
    
    /// Where "Add" puts new items: the selected group when exactly one group row is selected, else the sidebar group.
    var addTarget: UUID? {
        if let id = selection.single, rows.first(where: { $0.id == id })?.expandable == true {
            return id
        }
        return wrapper.selection
    }
    
    /// No entries anywhere: the list offers "New Bookmark" / "New Group" on right-click (#20).
    var isEmpty: Bool { housekeeper.storedEntries.isEmpty }

    /// Shows the create editor for `type`, adding into `addTarget` (toolbar "Add", ⌘N / ⇧⌘N).
    func requestCreate(_ type: EntryType) {
        requestCreate(type, parentId: addTarget)
    }

    /// Shows the create editor for `type`, adding into `parentId` (nil = root).
    func requestCreate(_ type: EntryType, parentId: UUID?) {
        creating = CreateRequest(type: type, parentId: parentId)
    }

    /// Called by the create editor after a successful save. Saving changed `storedEntries`,
    /// so the rows pipeline is guaranteed to emit again and `_reveal` decides there.
    func didCreate(_ id: UUID) {
        pendingReveal = id
    }

    /// Selects the pending new entry if visible. Once `rows` is computed from entries that contain it,
    /// the decision is final: a hidden entry stays unselected even after the filter is cleared.
    private func _reveal(rows: [Row], entries: [any Entry]) {
        guard let id = pendingReveal else { return }
        if rows.contains(where: { $0.id == id }) {
            pendingReveal = nil
            selection.click(id)
        } else if entries.contains(where: { $0.id == id }) {
            pendingReveal = nil
        }
    }

    /// Path bar: the single selected row's absolute path, else the sidebar group's path.
    var traceSegments: [TraceSegment] {        
        let id = selection.single ?? wrapper.selection
        
        var byId = [UUID: any Entry]()
        for entry in entries { byId[entry.id] = entry }

        var chain = [TraceSegment]()
        var visited = Set<UUID>()
        var next = id
        // `visited` guards against a corrupted parent cycle.
        while let current = next, let entry = byId[current], visited.insert(current).inserted {
            chain.append(TraceSegment(id: entry.id, title: entry.name, hint: entry.name, icon: entry.icon, container: entry.container))
            next = entry.parentId
        }
        let root = TraceSegment(id: nil, title: nil, hint: "root", icon: .system("infinity"), container: true)
        return [root] + chain.reversed()
    }

    /// Selects a path bar segment's group in the sidebar. Search and tag filter are left as they are.
    func selectTraceSegment(_ segment: TraceSegment) {
        guard segment.container else { return }
        wrapper.selection = segment.id
        wrapper.reveal = segment.id
    }

    func requestDelete(_ ids: [UUID]? = nil) {
        let targets = ids ?? selectedIds
        guard !targets.isEmpty else { return }
        pendingDeletion = targets
    }
    
    func requestOpen(_ ids: [UUID]? = nil) {
        let targets = openable(ids ?? selectedIds)
        guard !targets.isEmpty else { return }
        if targets.count > Self.openConfirmationThreshold {
            pendingOpen = targets
        } else {
            open(targets)
        }
    }
    
    func deletionPrompt(_ ids: [UUID]) -> (title: String, message: String) {
        let top = topmost(ids)
        let summary = summary(top)
        let title: String
        if top.count == 1, let entry = entries.findBy(id: top[0]) {
            title = "Delete \"\(entry.name)\"?"
        } else {
            title = "Delete \(summary.text)?"
        }
        let message = summary.hasGroups
            ? "All bookmarks and sub-groups inside will also get deleted. This action cannot be undone."
            : "This action cannot be undone."
        return (title, message)
    }
    
    var title: String {
        selectedGroup?.title ?? "All Bookmarks"
    }
    
    var bookmarkCount: Int {
        if let c = selectedGroup {
            return _bookmarks(c.relatedEntries(housekeeper.storedEntries)).count
        } else {
            return _bookmarks(housekeeper.storedEntries).count
        }
    }
    
    var groupCount: Int {
        if let c = selectedGroup {
            return _groups(c.relatedEntries(housekeeper.storedEntries)).count
        } else {
            return _groups(housekeeper.storedEntries).count
        }
    }
    
    func open(_ id: UUID) {
        guard let b = entries.findBy(id: id) as? Bookmark else { return }
        do {
            b.open()
            try housekeeper.asRecent(b)
        } catch {
            self.error = error
        }
    }

    func copy(_ id: UUID) {
        guard let actionable = entries.findBy(id: id) as? Actionable,
              actionable.copyable,
              let value = actionable.valueToCopy else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
    
    func delete(_ id: UUID) {
        delete([id])
    }

    /// Deletes the entries (and their descendants), saving once.
    /// Only clears the sidebar selection when the selected sidebar group itself got deleted.
    func delete(_ ids: [UUID]) {
        let stored = entries
        let targets = topmost(ids).compactMap { stored.findBy(id: $0) }
        guard !targets.isEmpty else { return }
        let removed = Set(targets.flatMap { entry -> [UUID] in
            [entry.id] + (entry.container ? entry.descendants(among: stored).map(\.id) : [])
        })
        do {
            try housekeeper.delete(entries: targets)
            if let sid = wrapper.selection, removed.contains(sid) {
                wrapper.selection = nil
            }
        } catch {
            self.error = error
        }
    }

    func open(_ ids: [UUID]) {
        ids.forEach { open($0) }
    }

    /// Copies bookmark URLs, one per line. Groups / non-copyable entries are skipped.
    func copy(_ ids: [UUID]) {
        let values = ids.compactMap { id -> String? in
            guard let a = entries.findBy(id: id) as? Actionable, a.copyable else { return nil }
            return a.valueToCopy
        }
        guard !values.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(values.joined(separator: "\n"), forType: .string)
    }

    /// Drops ids whose ancestor is also among `ids`.
    func topmost(_ ids: [UUID]) -> [UUID] {
        let stored = entries
        return WorkbenchSelection.topmost(ids) { stored.findBy(id: $0)?.parentId }
    }

    /// Ids that `open(_:)` would actually open.
    func openable(_ ids: [UUID]) -> [UUID] {
        ids.filter { entries.findBy(id: $0) is Bookmark }
    }

    /// Ids that `copy(_:)` would actually copy.
    func copyable(_ ids: [UUID]) -> [UUID] {
        ids.filter { ((entries.findBy(id: $0) as? Actionable)?.copyable ?? false) }
    }

    /// What the multi-row context menu offers for the current selection.
    struct MenuSummary {
        let targets: [UUID]
        let openable: [UUID]
        let copyable: [UUID]
        let deleteCount: Int
    }

    /// Computed once per render for the whole list (not per row); nil unless several rows are selected.
    func menuSummary() -> MenuSummary? {
        guard selection.count > 1 else { return nil }
        let targets = selectedIds
        var byId = [UUID: any Entry]()
        for entry in entries { byId[entry.id] = entry }
        let openable = targets.filter { byId[$0] is Bookmark }
        let copyable = targets.filter { (byId[$0] as? Actionable)?.copyable ?? false }
        let top = WorkbenchSelection.topmost(targets) { byId[$0]?.parentId }
        return MenuSummary(targets: targets, openable: openable, copyable: copyable, deleteCount: top.count)
    }

    /// e.g. "3 bookmarks and 2 groups", after dropping descendants of selected groups.
    func summary(_ ids: [UUID]) -> (text: String, hasGroups: Bool) {
        let targets = topmost(ids).compactMap { entries.findBy(id: $0) }
        let g = targets.filter { $0.container }.count
        let b = targets.count - g
        func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        let parts = [b > 0 ? plural(b, "bookmark") : nil, g > 0 ? plural(g, "group") : nil].compactMap { $0 }
        return (parts.joined(separator: " and "), g > 0)
    }
    
    func ungroup(_ id: UUID) {
        guard let entry = entries.findBy(id: id) else { return }
        do {
            try housekeeper.ungroup(entry: entry)
        } catch {
            self.error = error
        }
    }
    
    private func heirs(_ entries: [any Entry], _ selection: UUID?, _ excluding: Set<UUID>) -> [any Entry] {
        let group = housekeeper.storedEntries.first(where: { $0.id == selection }) as? Group
        return group.descendants(among: entries, excluding: excluding)
    }
    
    private func _groups(_ entries: [any Entry]) -> [Group] {
        entries.compactMap({ $0 as? Group })
    }
    
    private func _bookmarks(_ entries: [any Entry]) -> [Bookmark] {
        entries.compactMap({ $0 as? Bookmark })
    }
    
    private func trail(_ query: String, _ target: any Entry, _ entries: [any Entry], _ selectionId: UUID?) -> [Group] {
        var trail = [Group]()
        guard query.count <= 0 else {
            return trail
        }
        var pid = target.parentId
        while pid != nil {
            let group = entries.filter({ $0.id == pid }).compactMap({ $0 as? Group }).first
            if (pid == selectionId) {
                break
            }
            if let g = group  {
                trail.append(g)
            }
            pid = group?.parentId
        }
        return trail
    }
    
    private func _info(_ query: String, _ entry: any Entry, _ entries: [any Entry], _ hierarchy: Hierarchy, _ overrides: [UUID: Bool]) -> (String, String?, Bool, Bool, EntryType, Icon) {
        switch entry {
        case let b as Bookmark:
            // Full URL while searching; the cell condenses it around matches to fit its width.
            let path = query.count > 0 ? b.url.absoluteString : (b.url.host() ?? b.url.absoluteString)
            return (path, b.url.absoluteString, false, path.range(of: query, options: .caseInsensitive) != nil, .bookmark, b.icon)
        case let g as Group:
            let children = g.children(among: entries)
            let gcount = _groups(children).count
            let bookmarks = _bookmarks(children)
            var result = "\(bookmarks.count) bookmarks"
            if gcount > 0 {
                result += " / \(gcount) groups"
            }
            let hasChildren = children.count > 0
            let defaultExpanded = hierarchy == .descendant
            let expanded = (overrides[g.id] ?? defaultExpanded) && hasChildren
            let icon: Icon = !expanded && hasChildren ? .system("cube.box.fill") : .system("cube.box")
            return (result, nil, expanded, false, .directory, icon)
        default:
            fatalError("Impossible case")
        }
    }
}

extension WorkbenchViewModel {
    func indentColor(_ index: Int) -> Color {
        if index >= indentColorStorage.count {
            let colors = Array(repeating: Color.random, count: (index + 1) - indentColorStorage.count)
            indentColorStorage.append(contentsOf: colors)
        }
        return indentColorStorage[index]
    }
}

extension WorkbenchViewModel {
    struct Row: LeveledIdentifiable, Equatable {
        let id: UUID
        let icon: Icon
        let title: String
        let description: String
        let trail: [Group]
        let tags: [String]?
        let expanded: Bool
        let expandable: Bool
        let extra: String?
        let actionable: Bool
        let copyable: Bool
        let entryType: EntryType
        
        var level: Int { trail.count }
        
        static func == (lhs: Row, rhs: Row) -> Bool {
            lhs.id == rhs.id
        }
    }
}

/// Finder-style path shown at the bottom of the workbench.
extension WorkbenchViewModel {
    struct TraceSegment {
        /// nil for the root.
        let id: UUID?
        let title: String?
        let hint: String
        let icon: Icon
        let container: Bool
    }
}


extension WorkbenchViewModel {
    enum Hierarchy {
        case child
        case descendant
    }
}

extension WorkbenchViewModel {
    struct CreateRequest: Identifiable, Equatable {
        let id = UUID()
        let type: EntryType
        /// Captured when requested, so later selection changes don't move the new item.
        let parentId: UUID?
    }
}
