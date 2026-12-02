import AppKit

enum PhysicalKeyAction: Equatable {
    case text
    case backspace
    case reset
    case ignore
}

enum PhysicalKeyClassifier {
    static func classify(_ event: NSEvent) -> PhysicalKeyAction {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if !modifiers.intersection([.command, .control, .option, .function]).isEmpty {
            return .reset
        }

        if event.keyCode == 51 {
            return .backspace
        }

        if resetKeyCodes.contains(event.keyCode) {
            return .reset
        }

        if textKeyCodes.contains(event.keyCode) {
            return .text
        }

        return .ignore
    }

    private static let resetKeyCodes: Set<UInt16> = [
        48, 53, 71, 109, 110, 111, 113, 114,
        115, 116, 117, 118, 119, 120, 121,
        122, 123, 124, 125, 126,
    ]

    /// ANSI text, space, return, keypad digits and keypad punctuation.
    private static let textKeyCodes: Set<UInt16> = {
        var codes = Set(UInt16(0)...UInt16(50))
        codes.remove(48)  // Tab
        codes.remove(51)  // Backspace has its own reset path
        codes.remove(53)  // Escape
        codes.formUnion(36...38)
        codes.formUnion(65...70)
        codes.formUnion(75...82)
        codes.formUnion(83...92)
        return codes
    }()
}
