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
            return result
        }
        .receive(on: DispatchQueue.main)
        .sink(receiveValue: { [weak self] in self?.rows = $0 })
        .store(in: &_cancellables)

        $hierarchy
            .removeDuplicates()
            .sink(receiveValue: { [weak self] _ in
                self?.indentColorStorage = []
                self?.overrides = [:]
            })
            .store(in: &_cancellables)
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
        guard let entry = entries.findBy(id: id) else { return }
        do {
            try housekeeper.delete(entry: entry)
            wrapper.selection = nil
        } catch {
            self.error = error
        }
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
            let path = query.count > 0 ? b.url.absoluteString.condense(matching: query) : (b.url.host() ?? b.url.absoluteString)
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

extension WorkbenchViewModel {
    enum Hierarchy {
        case child
        case descendant
    }
}
