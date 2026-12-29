//
//  CursorAnchoredDragPreview.swift
//  Stash
//

import SwiftUI

/// Tracks where the cursor is inside a drag source and its size, so the drag preview can sit under the cursor.
///
/// SwiftUI on macOS lays the `onDrag` preview over the source view and keeps that offset from the cursor.
/// For a wide row the preview starts far from the cursor (centred on the row) and stays there for the
/// whole drag. Making the preview exactly the source's size, transparent except for the content placed
/// at the cursor, puts the content right under the cursor wherever the row was grabbed.
///
/// A plain reference box, not observed: the cursor location changes on every mouse move, and
/// only the preview (built when a drag starts) reads it, so writing it must not redraw the row.
final class DragAnchor {
    var location: CGPoint = .zero
    var size: CGSize = .zero
}

extension View {
    /// Records the cursor location and size of this view into `anchor`. Apply right before `.onDrag`.
    func trackingDragAnchor(_ anchor: DragAnchor) -> some View {
        self
            .onContinuousHover(coordinateSpace: .local) { phase in
                if case .active(let location) = phase {
                    anchor.location = location
                }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                anchor.size = size
            }
    }
}

/// A drag preview the size of the source, with `content` starting just left of the cursor, vertically centred on it.
struct CursorAnchoredDragPreview<Content: View>: View {
    let anchor: DragAnchor
    @ViewBuilder let content: () -> Content

    /// How far the content's leading edge sits left of the cursor.
    private let leadingInset: CGFloat = 16

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: max(anchor.size.width, 1), height: max(anchor.size.height, 1))
            content()
                .fixedSize()
                .alignmentGuide(.leading) { _ in -(anchor.location.x - leadingInset) }
                .alignmentGuide(.top) { d in -(anchor.location.y - d.height / 2) }
        }
    }
}
