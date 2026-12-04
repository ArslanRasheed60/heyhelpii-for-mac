import AppKit
import HelpiiDesign
import SwiftUI

/// Bubble shape: corner 17; tail 7 at a bottom corner.
public struct HomeSpaceBubbleShape: Shape {
    var isOutgoing: Bool
    var showsTail: Bool

    public init(isOutgoing: Bool, showsTail: Bool) {
        self.isOutgoing = isOutgoing
        self.showsTail = showsTail
    }

    public func path(in rect: CGRect) -> Path {
        var path = RoundedRectangle(cornerRadius: 17).path(in: rect)
        guard showsTail else { return path }
        let tail = NotchChatProvisional.bubbleTailWidth
        let x = isOutgoing ? rect.maxX : rect.minX
        let direction: CGFloat = isOutgoing ? 1 : -1
        var tip = Path()
        tip.move(to: CGPoint(x: x - direction * 10, y: rect.maxY))
        tip.addQuadCurve(to: CGPoint(x: x + direction * tail, y: rect.maxY), control: CGPoint(x: x, y: rect.maxY))
        tip.addQuadCurve(to: CGPoint(x: x, y: rect.maxY - 12), control: CGPoint(x: x, y: rect.maxY - 3))
        tip.closeSubpath()
        path.addPath(tip)
        return path
    }
}

public struct HomeSpaceMessageBubble: View {
    var text: String
    var isOutgoing: Bool
    var showsTail: Bool
    var lineLimit: Int?

    public init(text: String, isOutgoing: Bool, showsTail: Bool, lineLimit: Int? = nil) {
        self.text = text
        self.isOutgoing = isOutgoing
        self.showsTail = showsTail
        self.lineLimit = lineLimit
    }

    public var body: some View {
        Text(linkUnderlined(ReplyMarkdown.inlineAttributed(text)))
            .font(.system(size: 13))
            .lineSpacing(2)
            .lineLimit(lineLimit)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(isOutgoing ? Color.black.opacity(0.86) : HomeSpaceTheme.primary)
            .textSelection(.enabled)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(HomeSpaceBubbleShape(isOutgoing: isOutgoing, showsTail: showsTail)
                .fill(isOutgoing ? Color.white.opacity(NotchChatProvisional.outgoingBubbleFillOpacity) : HomeSpaceTheme.ink.opacity(NotchChatProvisional.incomingBubbleFillOpacity)))
    }

    private func linkUnderlined(_ source: AttributedString) -> AttributedString {
        var out = source
        for run in out.runs where run.link != nil { out[run.range].underlineStyle = .single }
        return out
    }
}

struct NotchHeyHelpiiMessageRow: View {
    let message: HeyHelpiiConversationMessage
    let isLastOfRun: Bool
    let captions: [NotchActionCaption]
    let openAttachment: (URL) -> Void

    private var isUser: Bool { message.role == .user }
    private var segments: [String] {
        if let segments = message.bubbleSegments, !segments.isEmpty { return segments }
        return message.content.isEmpty ? [] : [message.content]
    }

    var body: some View {
        HStack(spacing: 0) {
            if isUser { Spacer(minLength: 56) }
            VStack(alignment: isUser ? .trailing : .leading, spacing: 3) {
                if let paths = message.attachmentPaths, !paths.isEmpty {
                    NotchHeyHelpiiSentAttachments(paths: paths, open: openAttachment)
                        .padding(.bottom, segments.isEmpty ? 0 : 3)
                }
                VStack(alignment: isUser ? .trailing : .leading, spacing: 2) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                        HomeSpaceMessageBubble(text: segment, isOutgoing: isUser, showsTail: isLastOfRun && index == segments.count - 1)
                    }
                }
                .animation(.spring(response: 0.34, dampingFraction: 0.86), value: segments)
                if !captions.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(captions, id: \.self) { caption in
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Image(systemName: caption.symbolName).font(.system(size: 9, weight: .semibold)).frame(width: 11)
                                Text(caption.text).font(.system(size: 10.5)).lineLimit(2)
                            }
                            .foregroundStyle(HomeSpaceTheme.secondary)
                        }
                    }
                    .padding(.horizontal, 6)
                }
            }
            .frame(maxWidth: 390, alignment: isUser ? .trailing : .leading)
            if !isUser { Spacer(minLength: 56) }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
    }
}

/// `NotchHeyHelpiiSentAttachments { paths, open, thumbnails, hoveredPath }`: the files sent with a message as
/// overlapping 52 point pictures (`HStack(spacing: -18)`, padding 4, `spring(0.28, 0.78)` on the hovered one). Several
/// files lean by turns, a single one stands straight; the one under the pointer straightens, grows to 1.06 and comes to
/// the front. At most four show, then a `+N` capsule. A file that is gone is dimmed and can't be opened.
struct NotchHeyHelpiiSentAttachments: View {
    static let tilts: [Double] = [-5, 4, -2.5, 6]
    static let shownLimit = 4
    static let hoverScale: CGFloat = 1.06

    let paths: [String]
    let open: (URL) -> Void
    @ViewState private var thumbnails: [String: NSImage] = [:]
    @ViewState private var hoveredPath: String?

    /// No lean for a single file, else the table by position.
    static func tilt(index: Int, count: Int) -> Double {
        count > 1 ? tilts[index % tilts.count] : 0
    }

    /// The files left out after the first four.
    static func overflow(count: Int) -> Int? { count > shownLimit ? count - shownLimit : nil }

    var body: some View {
        HStack(spacing: -18) {
            ForEach(Array(paths.prefix(Self.shownLimit).enumerated()), id: \.element) { index, path in
                tile(path, index: index)
            }
            if let more = Self.overflow(count: paths.count) {
                Text("+\(more)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(HomeSpaceTheme.ink.opacity(0.85))
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Capsule().fill(HomeSpaceTheme.ink.opacity(0.14)))
                    .zIndex(200)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 4)
        .animation(.spring(response: 0.28, dampingFraction: 0.78), value: hoveredPath)
        .modifier(NotchAttachmentThumbnails(urls: paths.map(URL.init(fileURLWithPath:)), maxSide: 156, thumbnails: $thumbnails))
    }

    private func tile(_ path: String, index: Int) -> some View {
        let exists = FileManager.default.fileExists(atPath: path)
        let isHovered = hoveredPath == path
        return Button { open(URL(fileURLWithPath: path)) } label: {
            Group {
                if let image = thumbnails[path] {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Color.white.opacity(0.08)
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 11).fill(Color.white.opacity(0.3)))
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1.5)
        }
        .buttonStyle(.plain)
        .rotationEffect(.degrees(isHovered ? 0 : Self.tilt(index: index, count: paths.count)))
        .scaleEffect(isHovered ? Self.hoverScale : 1)
        .onHover { hoveredPath = $0 ? path : (hoveredPath == path ? nil : hoveredPath) }
        .disabled(!exists)
        .opacity(exists ? 1 : 0.45)
        .help(URL(fileURLWithPath: path).lastPathComponent)
        .zIndex(isHovered ? 100 : Double(index))
    }
}
