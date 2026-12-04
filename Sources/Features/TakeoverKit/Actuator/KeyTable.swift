import Foundation

/// Key names and virtual key codes.
public enum KeyTable {
    private static let functionKeyCodes: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]

    public static let keyCodes: [String: UInt16] = {
        var table: [String: UInt16] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
            "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
            "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34,
            "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46,
            ".": 47, "`": 50,
            "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
            "forwarddelete": 117, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
            "left": 123, "right": 124, "down": 125, "up": 126,
        ]
        for (index, code) in functionKeyCodes.enumerated() {
            table["f\(index + 1)"] = code
        }
        return table
    }()

    public static let escapeKeyCode: UInt16 = 53
    public static let returnKeyCode: UInt16 = 36
    public static let tabKeyCode: UInt16 = 48
    public static let spaceKeyCode: UInt16 = 49
    public static let vKeyCode: UInt16 = 9

    /// The shifted symbols and the base key each one is typed with.
    public static let shiftedSymbols: [Character: Character] = [
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
        "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/",
        "~": "`",
    ]

    /// Modifier names for key combos.
    public static func modifier(named name: String) -> SyntheticModifierFlags? {
        switch name {
        case "cmd", "command": .command
        case "shift": .shift
        case "opt", "option", "alt": .option
        case "ctrl", "control": .control
        case "fn": .function
        default: nil
        }
    }

    /// The order modifiers are pressed in, with their key codes; release is the reverse.
    public static let modifierPressOrder: [(flag: SyntheticModifierFlags, keyCode: UInt16)] = [
        (.control, 59), (.option, 58), (.shift, 56), (.command, 55), (.function, 63),
    ]

    public struct CharacterKey: Sendable, Equatable {
        public var keyCode: UInt16
        public var needsShift: Bool
    }

    /// The key that types `character`, or nil when none does. Such a character still types through its Unicode string,
    /// on key code 0.
    public static func key(for character: Character) -> CharacterKey? {
        switch character {
        case " ": return CharacterKey(keyCode: spaceKeyCode, needsShift: false)
        case "\n", "\r": return CharacterKey(keyCode: returnKeyCode, needsShift: false)
        case "\t": return CharacterKey(keyCode: tabKeyCode, needsShift: false)
        default: break
        }
        if let base = shiftedSymbols[character], let code = keyCodes[String(base)] {
            return CharacterKey(keyCode: code, needsShift: true)
        }
        let lowered = String(character).lowercased()
        guard let code = keyCodes[lowered] else { return nil }
        return CharacterKey(keyCode: code, needsShift: character.isUppercase)
    }
}

/// Model key spellings to the actuator's.
public enum ComputerKeyNormalizer {
    public static func normalize(_ key: String) -> String {
        let lowered = key.lowercased()
        switch lowered {
        case "meta", "super", "command", "cmd": return "cmd"
        case "control", "ctrl": return "ctrl"
        case "alt", "option", "opt": return "opt"
        case "enter", "return": return "return"
        case "esc", "escape": return "escape"
        case "arrowup", "up": return "up"
        case "arrowdown", "down": return "down"
        case "arrowleft", "left": return "left"
        case "arrowright", "right": return "right"
        case "backspace": return "delete"
        case "delete", "del": return "forwarddelete"
        case "pageup": return "pageup"
        case "pagedown": return "pagedown"
        case " ", "space", "spacebar": return "space"
        default: return lowered
        }
    }

    /// Modifiers a click may carry (`keys` on `click`). Only these four count.
    public static func clickFlags(from keys: [String]) -> SyntheticModifierFlags {
        var flags: SyntheticModifierFlags = []
        for key in keys {
            switch normalize(key) {
            case "cmd": flags.insert(.command)
            case "shift": flags.insert(.shift)
            case "opt": flags.insert(.option)
            case "ctrl": flags.insert(.control)
            default: break
            }
        }
        return flags
    }
}
