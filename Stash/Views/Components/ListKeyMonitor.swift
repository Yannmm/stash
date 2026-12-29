//
//  ListKeyMonitor.swift
//  Stash
//

import AppKit
import SwiftUI

/// Window-level keyboard routing and "list is active" tracking for a hand-rolled list.
///
/// SwiftUI focus on a ScrollView of custom rows is unreliable on macOS: a click often doesn't move
/// focus there, so `onKeyPress` never fires and a FocusState-driven highlight stays grey.
/// Like NSTableView in Finder, this treats the list as active whenever its window is key and no
/// text field is editing, and handles keys before the main menu sees them (so ⌘A / ⌘⌫ reach the list).
struct ListKeyMonitor: NSViewRepresentable {
    @Binding var isActive: Bool
    /// Return true when the event was handled; it is then swallowed.
    let onKey: (NSEvent) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        context.coordinator.parent = self
        let view = MonitorView()
        view.coordinator = context.coordinator
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class MonitorView: NSView {
        weak var coordinator: Coordinator?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            coordinator?.attach(view: self, window: window)
        }

        // Never intercept clicks; this view only listens.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    final class Coordinator {
        var parent: ListKeyMonitor?
        private weak var view: NSView?
        private weak var window: NSWindow?
        private var monitors: [Any] = []
        private var observers: [NSObjectProtocol] = []
        private var responderObservation: NSKeyValueObservation?

        deinit { detach() }

        func attach(view: NSView, window: NSWindow?) {
            detach()
            guard let window else { return }
            self.view = view
            self.window = window

            if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
                guard let self, let parent = self.parent, self.accepts(event) else { return event }
                return parent.onKey(event) ? nil : event
            }) {
                monitors.append(keys)
            }

            // Clicking into the list ends text editing (e.g. the toolbar search field), like Finder.
            if let clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
                guard let self, let view = self.view, let window = self.window,
                      event.window === window, self.isEditingText else { return event }
                let point = view.convert(event.locationInWindow, from: nil)
                if view.bounds.contains(point) {
                    window.makeFirstResponder(nil)
                }
                return event
            }) {
                monitors.append(clicks)
            }

            let center = NotificationCenter.default
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    self?.refresh()
                })
            }
            responderObservation = window.observe(\.firstResponder) { [weak self] _, _ in
                DispatchQueue.main.async { self?.refresh() }
            }
            DispatchQueue.main.async { [weak self] in self?.refresh() }
        }

        func detach() {
            monitors.forEach(NSEvent.removeMonitor)
            monitors = []
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            responderObservation = nil
        }

        /// The field editor (an NSTextView) is first responder while any text field is editing.
        private var isEditingText: Bool { window?.firstResponder is NSText }

        private func accepts(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, window.isKeyWindow,
                  window.attachedSheet == nil else { return false }
            return !isEditingText
        }

        private func refresh() {
            let active = (window?.isKeyWindow ?? false) && !isEditingText
            if parent?.isActive != active {
                parent?.isActive = active
            }
        }
    }
}
