//
//  AppDelegate+NSMenu.swift
//  Stash
//
//  Created by Rayman on 2025/2/10.
//

import AppKit
import SwiftUI
import Kingfisher

@MainActor
extension AppDelegate {
    
    func generateMenu(from entries: [any Entry], recentlyVisited: [(any Entry, String)], collapseRecentlyVisited: Bool, syncStatus: Synchronizer.Status?) -> NSMenu {
        let menu = NSMenu()
        addHistory(menu, recentlyVisited, collapseRecentlyVisited)
        addEntries(menu, entries)
        addGuide(menu, entries)
        addSyncStatus(menu, syncStatus)
        addActions(menu)
        forceImageVisibility(menu)
        return menu
    }

    /// macOS 27+ hides menu item images by default; opt every item (recursively) back in.
    private func forceImageVisibility(_ menu: NSMenu) {
        guard #available(macOS 27.0, *) else { return }
        for item in menu.items {
            item.preferredImageVisibility = .visible
            if let submenu = item.submenu {
                forceImageVisibility(submenu)
            }
        }
    }

    private func addHistory(_ menu: NSMenu, _ history: [(any Entry, String)], _ collapseRecentlyVisited: Bool ) {
        if !history.isEmpty {
            if collapseRecentlyVisited {
                let item = NSMenuItem(title: "Recently Visited", action: nil, keyEquivalent: "")
                let image = NSImage(systemSymbolName: "clock.fill", accessibilityDescription: nil)
                image?.isTemplate = true
                item.image = image?.tint(color: Color.theme)
                let submenu = NSMenu()
                g(menu: submenu, entries: history.map({ $0.0 }), parentId: nil, keyEquivalents: history.map({ $0.1 }))
                item.submenu = submenu
                menu.addItem(item)
            } else {
                let item = NSMenuItem(title: "Recently Visited", action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.addItem(item)
                g(menu: menu, entries: history.map({ $0.0 }), parentId: nil, keyEquivalents: history.map({ $0.1 }))
            }
            menu.addItem(NSMenuItem.separator())
        }
    }
    
    private func addGuide(_ menu: NSMenu, _ entries: [any Entry]) {
        var items = [
            NSMenuItem(title: "Welcom to Nustash! 🐿️", action: nil, keyEquivalent: ""),
        ] as [NSMenuItem]
        
        if entries.count > 0 {
            items.insert(NSMenuItem.separator(), at: 0)
        }
        
        items.forEach { menu.addItem($0) }
    }
    
    /// Sync approach and auth status, an error icon replaces the sync icon on failure, opens settings on tap.
    private func addSyncStatus(_ menu: NSMenu, _ status: Synchronizer.Status?) {
        guard let status else { return }
        let item = NSMenuItem(title: status.summary, action: #selector(settings), keyEquivalent: "")
        let image = NSImage(systemSymbolName: status.symbol,
                            accessibilityDescription: status.failed ? "Sync error" : nil)
        image?.isTemplate = true
        item.image = image?.tint(color: status.failed ? Color(nsColor: .systemRed) : Color.theme)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(item)
        menu.addItem(NSMenuItem.separator())
    }
    
    private func addActions(_ menu: NSMenu) {
        menu.addItem(NSMenuItem(title: "Manage", action: #selector(manage), keyEquivalent: "m"))
        menu.addItem(NSMenuItem(title: "Search", action: #selector(search), keyEquivalent: "s"))
        menu.addItem(NSMenuItem(title: "Settings", action: #selector(settings), keyEquivalent: "t"))
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: ""))
    }
    
    private func addEntries(_ menu: NSMenu, _ entries: [any Entry]) {
        g(menu: menu, entries: entries, parentId: nil, keyEquivalents: [])
    }

    private func g(menu: NSMenu, entries: [any Entry], parentId: UUID?, keyEquivalents: [String]) {
        for (index, entry) in entries.filter({ $0.parentId == parentId }).enumerated() {
            let item = CustomMenuItem(title: entry.name, action: #selector(action(_:)), keyEquivalent: "", with: entry)
            
            let title = NSMutableAttributedString(string: entry.name, attributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)])
            title.append((" " + (entry.hashtags ?? []).joined(separator: " ")).highlightHashtags())
            item.attributedTitle = title
            
            item.keyEquivalentModifierMask = []
            if index <= keyEquivalents.count - 1 {
                item.keyEquivalent = keyEquivalents[index]
            }
            
            let children = entry.children(among: entries)
            switch entry.icon {
            case Icon.system(let name):
                let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
                image?.isTemplate = true
                item.image = image?.tint(color: (entry.container && children.isEmpty) ? Color(NSColor.lightGray) : Color.theme)
            case Icon.favicon(let url):
                setFavicon(url, item)
            case Icon.local(let url):
                let i = NSWorkspace.shared.icon(forFile: url.path)
                i.size = NSImage.Constant.scaledSize1
                item.image = i
            }
            
            if entry.container {
                if !children.isEmpty {
                    let submenu = NSMenu()
                    g(menu: submenu, entries: entries, parentId: entry.id, keyEquivalents: keyEquivalents)
                    item.submenu = submenu
                } else {
                    item.isEnabled = false
                }
            }
            item.toolTip = getTooltip(entry, childrenCount: children.count)
            menu.addItem(item)
        }
    }
    
    private func getTooltip(_ entry: any Entry, childrenCount: Int) -> String? {
        switch entry {
        case let b as Bookmark:
            return b.url.absoluteString
        case let g as Group:
            return nil
        default:
            return nil
        }
    }
    
    private func setFavicon(_ url: URL, _ item: NSMenuItem) {
        let options: KingfisherOptionsInfo = [
            .processor(EmptyFaviconReplacer(url: url) |>
                       ResizingImageProcessor(referenceSize: CGSize(width: NSImage.Constant.side1, height: NSImage.Constant.side1), mode: .aspectFit)),
            .scaleFactor(NSScreen.main?.backingScaleFactor ?? 2),
            .cacheOriginalImage,
            .onFailureImage({
                let image = NSImage.drawFavicon(from: url.firstDomainLetter)
                image.size = CGSize(width: NSImage.Constant.side1, height: NSImage.Constant.side1)
                return image
            }())
        ]
        
        // 4. Set image with completion handler to ensure it's set
        item.kf.setImage(
            with: url,
            options: options
        )
    }
    
    @objc private func action(_ sender: CustomMenuItem) {
        guard let entry = sender.object else { return }
        act(upon: entry)
    }
    
    internal func act(upon entry: any Entry) {
        if let b = entry as? Bookmark {
            do {
                try housekeeper.asRecent(b)
                b.open()
            } catch {
                ErrorTracker.shared.add(error)
            }
            
        }
    }
}


var leftyKeystrokes: [String] {
    [
        "1", "2", "3", "4", "5",
        "q", "w", "e", "r", "t",
        "a", "s", "d", "f", "g",
        "z", "x", "c", "v", "b",
    ]
}
