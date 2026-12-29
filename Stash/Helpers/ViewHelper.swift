//
//  ViewHelper.swift
//  Stash
//
//  Created by Yan Meng on 2025/7/25.
//

import SwiftUI
import Kingfisher

enum ViewHelper {
    @MainActor @ViewBuilder
    static func icon(_ icon: Icon?, side: CGFloat) -> some View {
        if let i = icon {
            switch (i) {
            case .system(let name):
                // Size SF Symbols via font, not `.resizable()`: resizing fits each
                // symbol's own bounding box, so variants like `cube.box` and
                // `cube.box.fill` end up at different sizes and visibly jump when swapped.
                Image(systemName: name)
                    .font(.system(size: side))
                    .frame(width: side, height: side, alignment: .center)
                    .foregroundStyle(Color.theme)
            case .favicon(let url):
                KFImage.url(url)
                    .appendProcessor(EmptyFaviconReplacer(url: url))
                    .scaleFactor(NSScreen.main?.backingScaleFactor ?? 2)
                    .cacheOriginalImage()
                    .loadDiskFileSynchronously()
                    .onSuccess { result in }
                    .onFailure { error in }
                    .onFailureImage(NSImage.drawFavicon(from: url.firstDomainLetter))
                    .resizable()
                    .frame(width: side, height: side)
            case .local(let url):
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: side, height: side)
            }
        }
    }

    /// `icon(_:side:)` for one-shot snapshots such as drag previews.
    ///
    /// `KFImage` loads in `onAppear` and draws nothing until the result lands. A preview snapshotted
    /// before that, as the first `onDrag` preview is, comes out without its favicon. So favicons here
    /// are read synchronously from the memory cache the visible row already filled, falling back to
    /// the letter favicon, and drawn as a plain `Image`.
    @MainActor @ViewBuilder
    static func snapshotIcon(_ icon: Icon?, side: CGFloat) -> some View {
        if case .favicon(let url) = icon {
            Image(nsImage: cachedFavicon(url) ?? NSImage.drawFavicon(from: url.firstDomainLetter))
                .resizable()
                .frame(width: side, height: side)
        } else {
            self.icon(icon, side: side)
        }
    }

    /// The favicon `icon(_:side:)` cached for `url`, if it is in memory. Same processor, so same cache key.
    static func cachedFavicon(_ url: URL) -> NSImage? {
        ImageCache.default.retrieveImageInMemoryCache(
            forKey: url.cacheKey,
            options: [.processor(DefaultImageProcessor.default |> EmptyFaviconReplacer(url: url))]
        )
    }
}

struct HeightSignal: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct VisibleRangeSignal: PreferenceKey {
    static var defaultValue: [Int: ClosedRange<CGFloat>] = [:]
    static func reduce(value: inout [Int: ClosedRange<CGFloat>], nextValue: () -> [Int: ClosedRange<CGFloat>]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
    
    /// Compute which indexes are fully visible inside the container height
    static func computeVisibleRange(from values: [Int: ClosedRange<CGFloat>], containerHeight: CGFloat) -> Range<Int> {
        let visible = values
            .filter { $0.value.lowerBound >= 0 && $0.value.upperBound <= containerHeight }
            .map { $0.key }
            .sorted()
        
        if let first = visible.first, let last = visible.last {
            return first..<last+1
        } else {
            return 0..<0
        }
    }
}
