import Foundation

/// The two switches over the lesson pipeline.
///
/// Reading the keys is the one recorded difference.
public struct LessonFeatureFlags: Sendable, Equatable {
    public static let keepsDrawingsInChatKey = "HelpiiScreenDrawingKeepsDrawingsInChat"
    public static let savesLessonsKey = "HelpiiScreenDrawingSavesLessons"
    /// Client capability sent with brain requests only when saving can succeed.
    public static let savesDrawingsCapability = "saves_drawings"

    /// Auto-save plus a chat row, from one spoken line.
    public var keepsDrawingsInChat: Bool
    /// Recents plus the Save offer, from three spoken lines and a `lessonTitle(...)`.
    public var savesLessons: Bool

    public init(keepsDrawingsInChat: Bool = false, savesLessons: Bool = false) {
        self.keepsDrawingsInChat = keepsDrawingsInChat
        self.savesLessons = savesLessons
    }

    public init(defaults: UserDefaults) {
        self.init(
            keepsDrawingsInChat: defaults.bool(forKey: Self.keepsDrawingsInChatKey),
            savesLessons: defaults.bool(forKey: Self.savesLessonsKey)
        )
    }

    /// `a() || b()` before allocating a recorder.
    public var createsRecorder: Bool { keepsDrawingsInChat || savesLessons }

    /// `flagB` is forced false when `flagA` is true.
    public var offersSave: Bool { savesLessons && !keepsDrawingsInChat }

    /// `savesLessons`: with only the chat flag on, everything is auto-saved and the model has nothing to offer.
    public var advertisesSavesDrawings: Bool { savesLessons }

    /// Entries to merge into a brain request's capability dictionary. Empty while the flags are off, as.
    public var clientCapabilities: [String: Bool] {
        advertisesSavesDrawings ? [Self.savesDrawingsCapability: true] : [:]
    }
}
