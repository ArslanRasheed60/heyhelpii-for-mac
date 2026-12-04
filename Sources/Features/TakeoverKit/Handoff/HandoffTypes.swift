import CoreGraphics
import Foundation

/// A region queued for the next delivery.
public struct HandoffQueuedRegionScreenshot: Sendable, Equatable, Identifiable {
    public var id: UUID
    public var rectInAppKitGlobalCoords: CGRect
    public var pngImageData: Data

    public init(id: UUID = UUID(), rectInAppKitGlobalCoords: CGRect, pngImageData: Data) {
        self.id = id
        self.rectInAppKitGlobalCoords = rectInAppKitGlobalCoords
        self.pngImageData = pngImageData
    }
}

public enum HandoffCommentSource: String, Sendable, Equatable {
    case voice
    case text
    case empty
}

public enum HandoffPostDragAction: Sendable, Equatable, CaseIterable {
    case queueOnly
    case text
    case voice
}

public enum HandoffDeliveryError: Error, Sendable, Equatable {
    case pasteboardRewriteFailed
    case targetActivationFailed
    case keystrokeSynthesisFailed
    case tempDirectoryUnavailable
    case imageWriteFailed
}

public enum HandoffDeliveryStrategy: String, Sendable, Equatable {
    case pidTargetedPasteAndReturn
    case frontmostTypeTextAndReturn

    /// Obsidian takes typed text at the front; everything else takes a paste aimed at its process.
    public static func strategy(forBundleIdentifier bundleIdentifier: String?) -> HandoffDeliveryStrategy {
        bundleIdentifier == "md.obsidian" ? .frontmostTypeTextAndReturn : .pidTargetedPasteAndReturn
    }
}

public struct HandoffPayloadImage: Sendable, Equatable {
    public var imageData: Data
    public var preferredFileExtension: String

    public init(imageData: Data, preferredFileExtension: String = "png") {
        self.imageData = imageData
        self.preferredFileExtension = preferredFileExtension
    }
}

public struct HandoffPayload: Sendable, Equatable {
    public var images: [HandoffPayloadImage]
    public var commentText: String

    public init(images: [HandoffPayloadImage], commentText: String) {
        self.images = images
        self.commentText = commentText
    }
}

public struct HandoffDeliveryResult: Sendable, Equatable {
    public var writtenImageFilePaths: [String]
    public var didSynthesizeSubmitKeystroke: Bool
    public var deliveredToAppDisplayName: String

    public init(writtenImageFilePaths: [String], didSynthesizeSubmitKeystroke: Bool, deliveredToAppDisplayName: String) {
        self.writtenImageFilePaths = writtenImageFilePaths
        self.didSynthesizeSubmitKeystroke = didSynthesizeSubmitKeystroke
        self.deliveredToAppDisplayName = deliveredToAppDisplayName
    }
}

/// What gets pasted or typed.
public enum HandoffPayloadText {
    public static func references(paths: [String]) -> String {
        paths.map { "@\($0)" }.joined(separator: " ")
    }

    /// `@a @b\n\ncomment`, or either part alone.
    public static func pasted(comment: String, paths: [String]) -> String {
        let references = references(paths: paths)
        let trimmed = comment.trimmedForTakeOver
        if paths.isEmpty { return trimmed }
        if trimmed.isEmpty { return references }
        return "\(references)\n\n\(trimmed)"
    }

    /// One line, since typing a newline would submit. `@a @b comment`, or either part alone.
    public static func typed(comment: String, paths: [String]) -> String {
        let references = references(paths: paths)
        let collapsed = comment.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        if paths.isEmpty { return collapsed }
        if collapsed.isEmpty { return references }
        return "\(references) \(collapsed)"
    }
}

/// Pure placement of the Handoff windows, in AppKit coordinates (origin bottom left).
public enum HandoffLayout {
    public static let indicatorFallbackSize = CGSize(width: 180, height: 36)
    public static let indicatorInitialSize = CGSize(width: 180, height: 40)
    public static let indicatorMargin: CGFloat = 8
    public static let voicePillFallbackSize = CGSize(width: 220, height: 40)
    public static let voicePillAnchorGap: CGFloat = 16
    public static let voicePillMargin: CGFloat = 12
    public static let indicatorAndPillWindowLevel = 3
    public static let regionWindowLevel = 8
    public static let minimumRegionSide: CGFloat = 6

    public static func indicatorFrame(anchor: CGRect, fittingSize: CGSize, screen: CGRect?) -> CGRect {
        let size = fittingSize.width > 0 && fittingSize.height > 0 ? fittingSize : indicatorFallbackSize
        var x = anchor.maxX + indicatorMargin
        var y = anchor.minY - size.height - indicatorMargin
        if let screen {
            if x + size.width > screen.maxX - indicatorMargin {
                x = anchor.minX - size.width - indicatorMargin
            }
            if x < screen.minX + indicatorMargin {
                x = screen.minX + indicatorMargin
            }
            if y < screen.minY + indicatorMargin {
                y = anchor.maxY + indicatorMargin
            }
            if y + size.height > screen.maxY - indicatorMargin {
                y = screen.maxY - size.height - indicatorMargin
            }
        }
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    public static func voicePillFrame(anchor: CGPoint, fittingSize: CGSize, screen: CGRect?) -> CGRect {
        let size = fittingSize.width > 0 && fittingSize.height > 0 ? fittingSize : voicePillFallbackSize
        var x = anchor.x - size.width / 2
        var y = anchor.y - size.height - voicePillAnchorGap
        if let screen {
            x = min(max(x, screen.minX + voicePillMargin), screen.maxX - size.width - voicePillMargin)
            y = min(max(y, screen.minY + voicePillMargin), screen.maxY - size.height - voicePillMargin)
        }
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    /// The action bar under the selection, or over it when there is no room. `bounds` and `selection` are the canvas's
    /// coordinates.
    public static func actionBarOrigin(selection: CGRect, barSize: CGSize, bounds: CGRect) -> CGPoint {
        let inset: CGFloat = 16
        let gap: CGFloat = 12
        let x = min(max(selection.midX - barSize.width / 2, inset), max(inset, bounds.maxX - barSize.width - inset))
        var y = selection.minY - gap - barSize.height
        if y < inset { y = selection.maxY + gap }
        y = min(max(y, inset), max(inset, bounds.height - barSize.height - inset))
        return CGPoint(x: x, y: y)
    }

    public static let actionBarInitialSize = CGSize(width: 320, height: 52)
}

/// Copy for the Handoff surfaces.
public enum HandoffCopy {
    public static let bannerDragging = "Drag to capture screenshot  •  Esc or right-click to cancel"
    public static let bannerFrozen = "Pick an action below  •  Esc or right-click to cancel"
    public static let dontSendYet = "Don't send yet"
    public static let sendWithText = "Send with text"
    public static let sendWithVoice = "Send with voice"
    public static let targetAppFallback = "target app"
    public static let listeningClickToStop = "Listening… click to stop"
    public static let unknownBundle = "unknown"

    public static func indicator(appName: String) -> String { "Handoff → \(appName)" }

    public static func queuedTitle(count: Int) -> String { count == 1 ? "Region queued" : "\(count) regions queued" }
    public static let queuedSubtitle = "Pick text or voice to send."
    public static let sentTitle = "Sent"
    public static func sentSubtitle(appName: String) -> String { "Pasted into \(appName)." }

    // Capture errors, domain `HandoffRegionSelect`.
    public static let captureErrorDomain = "HandoffRegionSelect"
    public static let noScreenForRect = "The chosen area is not on any screen."
    public static let noDisplayForScreen = "Could not find the display for that screen."
    public static let pngEncodingFailed = "Could not save the area capture as a PNG."
}

/// The drag on the region overlay.
public struct HandoffRegionSelectModel: Sendable, Equatable {
    public enum Completion: Sendable, Equatable {
        case ignored
        case cancelled
        /// Too small to mean anything: hide without capturing.
        case tooSmall
        case captured(CGRect)
    }

    public private(set) var start: CGPoint?
    public private(set) var end: CGPoint?
    public private(set) var isFrozen = false

    public init() {}

    public mutating func mouseDown(at point: CGPoint) {
        guard !isFrozen else { return }
        start = point
        end = point
    }

    public mutating func mouseDragged(to point: CGPoint) {
        guard !isFrozen, start != nil else { return }
        end = point
    }

    public mutating func mouseUp(at point: CGPoint) -> Completion {
        guard !isFrozen else { return .ignored }
        guard start != nil else { return .cancelled }
        end = point
        isFrozen = true
        guard let rect = selection else { return .cancelled }
        guard rect.width >= HandoffLayout.minimumRegionSide, rect.height >= HandoffLayout.minimumRegionSide else {
            return .tooSmall
        }
        return .captured(rect)
    }

    public var selection: CGRect? {
        guard let start, let end else { return nil }
        return CGRect(
            x: min(start.x, end.x), y: min(start.y, end.y),
            width: abs(start.x - end.x), height: abs(start.y - end.y))
    }

    public var bannerText: String { isFrozen ? HandoffCopy.bannerFrozen : HandoffCopy.bannerDragging }
    /// Crosshair until frozen, then arrow.
    public var usesCrosshairCursor: Bool { !isFrozen }
}
