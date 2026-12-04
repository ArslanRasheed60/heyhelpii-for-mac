/// Modifier bits, raw values identical to `NSEvent.ModifierFlags` and `CGEventFlags`.
public struct ModifierMask: OptionSet, Hashable, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }

    public static let capsLock = ModifierMask(rawValue: 0x10000)
    public static let shift = ModifierMask(rawValue: 0x20000)
    public static let control = ModifierMask(rawValue: 0x40000)
    public static let option = ModifierMask(rawValue: 0x80000)
    public static let command = ModifierMask(rawValue: 0x100000)
    public static let function = ModifierMask(rawValue: 0x800000)

    /// The only five modifiers a shortcut may use.
    public static let managed: ModifierMask = [.control, .option, .command, .shift, .function]
    public static let deviceIndependent = ModifierMask(rawValue: 0xffff0000)
    /// Device independent flags minus Caps Lock, what detectors compare.
    public static let deviceIndependentWithoutCapsLock = deviceIndependent.subtracting(.capsLock)

    public var managedOnly: ModifierMask { intersection(.managed) }
    public var independentFlags: ModifierMask { intersection(.deviceIndependentWithoutCapsLock) }
}

public enum HelpiiHotkeyModifier: String, CaseIterable, Hashable, Sendable {
    case control, option, command, shift, function

    public var flag: ModifierMask {
        switch self {
        case .control: .control
        case .option: .option
        case .command: .command
        case .shift: .shift
        case .function: .function
        }
    }

    public var displayName: String {
        switch self {
        case .control: "Control"
        case .option: "Option"
        case .command: "Command"
        case .shift: "Shift"
        case .function: "Fn"
        }
    }

    public var symbol: String {
        switch self {
        case .control: "⌃"
        case .option: "⌥"
        case .command: "⌘"
        case .shift: "⇧"
        case .function: "fn"
        }
    }

    public static func ordered(in mask: ModifierMask) -> [HelpiiHotkeyModifier] {
        allCases.filter { mask.contains($0.flag) }
    }
}
