import AppKit

/// The app is an `.accessory` agent with no main menu, so there is no app or Edit menu to turn
/// ⌘Q and ⌘A/⌘C/⌘V/⌘X/⌘Z into actions. Its windows route them here instead.
enum KeyEquivalents {
    static func perform(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let action: Selector
        switch (flags, event.charactersIgnoringModifiers?.lowercased()) {
        case (.command, "q"):
            NSApp.terminate(nil)
            return true
        case (.command, "a"): action = #selector(NSResponder.selectAll(_:))
        case (.command, "c"): action = #selector(NSText.copy(_:))
        case (.command, "v"): action = #selector(NSText.paste(_:))
        case (.command, "x"): action = #selector(NSText.cut(_:))
        case (.command, "z"): action = Selector(("undo:"))
        case ([.command, .shift], "z"): action = Selector(("redo:"))
        default: return false
        }
        return NSApp.sendAction(action, to: nil, from: nil)
    }
}
