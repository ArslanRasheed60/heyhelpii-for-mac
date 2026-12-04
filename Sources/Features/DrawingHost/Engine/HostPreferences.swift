import Foundation

public struct HostPreferences {
    public static let streamModeKey = "HelpiiStreamMode"
    public static let javaScriptJITKey = "HelpiiJavaScriptJIT"
    public static let voiceCaptionsKey = "HelpiiScreenDrawingVoiceCaptions"
    public static let inkKey = "overlayCursorColorHex"
    public static let annotationKey = "screenHighlightDrawingDevelopmentPreviewEnabled"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// `figuresFloat`. Default false.
    public var figuresFloat: Bool { defaults.bool(forKey: Self.streamModeKey) }
    /// Default false.
    public var voiceCaptions: Bool {
        get { defaults.bool(forKey: Self.voiceCaptionsKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.voiceCaptionsKey) }
    }
    public var inkHex: String? { defaults.string(forKey: Self.inkKey) }
    /// Default true when absent.
    public var annotationEnabled: Bool {
        get { defaults.object(forKey: Self.annotationKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.annotationKey) }
    }
    /// Only when set and false: the app turns JIT off once at launch. `applyJavaScriptJITPreference`.
    public var disablesJavaScriptJIT: Bool {
        defaults.object(forKey: Self.javaScriptJITKey) as? Bool == false
    }

    /// Call at app start.
    public func applyJavaScriptJITPreference(touchContextClass: () -> Void) {
        guard disablesJavaScriptJIT else { return }
        setenv("JSC_useJIT", "false", 1)
        touchContextClass()
        unsetenv("JSC_useJIT")
    }
}
