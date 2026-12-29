//
//  DragPreviewIconTests.swift
//  StashTests
//

import AppKit
import SwiftUI
import Testing
@testable import Nustash

/// The Workbench drag preview is snapshotted once. Its favicon must come from what the visible
/// row already loaded, not from a `KFImage` that starts loading only when it appears.
@MainActor
@Suite("Drag preview icon")
struct DragPreviewIconTests {
    @Test func previewUsesFaviconTheRowLoaded() async throws {
        let url = try redPNG()
        #expect(ViewHelper.cachedFavicon(url) == nil)

        // The visible Workbench row: a live KFImage, given time to load.
        let row = NSHostingView(rootView: ViewHelper.icon(.favicon(url), side: 16))
        row.frame = NSRect(x: 0, y: 0, width: 16, height: 16)
        let window = NSWindow(contentRect: row.frame, styleMask: [], backing: .buffered, defer: false)
        window.contentView = row
        for _ in 0..<100 where ViewHelper.cachedFavicon(url) == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(ViewHelper.cachedFavicon(url) != nil, "row's favicon not found under the preview's cache key")

        // The preview: one pass, no run loop.
        let preview = NSHostingView(rootView: ViewHelper.snapshotIcon(.favicon(url), side: 16))
        preview.frame = NSRect(x: 0, y: 0, width: 16, height: 16)
        let snap = try #require(preview.bitmapImageRepForCachingDisplay(in: preview.bounds))
        preview.cacheDisplay(in: preview.bounds, to: snap)
        #expect(redPixelCount(snap) > 200, "favicon missing from one-shot preview")
    }

    private func redPNG() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("favicon-\(UUID().uuidString).png")
        let image = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            NSColor.red.setFill(); rect.fill(); return true
        }
        let tiff = try #require(image.tiffRepresentation)
        let rep = try #require(NSBitmapImageRep(data: tiff))
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: url)
        return url
    }

    private func redPixelCount(_ rep: NSBitmapImageRep) -> Int {
        var count = 0
        for x in 0..<rep.pixelsWide {
            for y in 0..<rep.pixelsHigh {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if c.alphaComponent > 0.5, c.redComponent > 0.8, c.greenComponent < 0.3 { count += 1 }
            }
        }
        return count
    }
}
