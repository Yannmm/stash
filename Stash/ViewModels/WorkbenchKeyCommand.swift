//
//  WorkbenchKeyCommand.swift
//  Stash
//

import AppKit

/// Finder-style Workbench list keys (#20). Pure mapping from a key press to a command,
/// so every binding is unit-testable; `Workbench.handleKey` only performs the command.
enum WorkbenchKeyCommand: Equatable {
    case moveSelection(WorkbenchSelection.Direction)
    case extendSelection(WorkbenchSelection.Direction)
    case selectAll
    case newBookmark
    case newGroup
    case edit
    case delete
    case open
    case clearSelection

    enum KeyCode {
        static let a: UInt16 = 0
        static let i: UInt16 = 34
        static let n: UInt16 = 45
        static let returnKey: UInt16 = 36
        static let space: UInt16 = 49
        static let delete: UInt16 = 51
        static let escape: UInt16 = 53
        static let enter: UInt16 = 76
        static let forwardDelete: UInt16 = 117
        static let down: UInt16 = 125
        static let up: UInt16 = 126
    }

    /// Returns nil for keys the list doesn't handle (they then pass through).
    static func command(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> WorkbenchKeyCommand? {
        let flags = modifiers.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        let plain = flags.isEmpty
        let command = flags == .command
        let shiftCommand = flags == [.shift, .command]

        switch keyCode {
        case KeyCode.up, KeyCode.down:
            let direction: WorkbenchSelection.Direction = keyCode == KeyCode.up ? .up : .down
            if plain { return .moveSelection(direction) }
            if flags == .shift { return .extendSelection(direction) }
            return nil
        case KeyCode.a where command:
            return .selectAll
        case KeyCode.n where command:
            return .newBookmark
        case KeyCode.n where shiftCommand:
            // Finder: ⇧⌘N is New Folder.
            return .newGroup
        case KeyCode.returnKey where plain, KeyCode.enter where plain, KeyCode.i where command:
            // Finder: Return renames, ⌘I is Get Info. Stash has one editor for both.
            return .edit
        case KeyCode.delete where command, KeyCode.forwardDelete where command:
            // ⌘⌫ only; plain ⌫ stays unbound to avoid accidental deletes.
            return .delete
        case KeyCode.space where plain:
            return .open
        case KeyCode.escape where plain:
            return .clearSelection
        default:
            return nil
        }
    }
}
