import AppKit
import CoreText
import SwiftUI
import Testing
@testable import HelpiiDesign

@Suite struct FontResolverTests {
    @Test func systemOnlyFallsBackToTheSystemFont() {
        let resolver = HelpiiFontResolver.systemOnly
        #expect(resolver.ctFont(named: "HelpiiDraw-PatrickHand", size: 14) == nil)
        let font = resolver.nsFont(named: "HelpiiDraw-PatrickHand", size: 14, fallbackWeight: .semibold)
        #expect(font.pointSize == 14)
        #expect(font.fontName == NSFont.systemFont(ofSize: 14, weight: .semibold).fontName)
    }

    @Test func injectedLookupIsUsedByName() {
        let resolver = HelpiiFontResolver { name, size in
            name == "known" ? CTFontCreateWithName("Helvetica" as CFString, size, nil) : nil
        }
        #expect(resolver.nsFont(named: "known", size: 20).familyName == "Helvetica")
        #expect(resolver.nsFont(named: "known", size: 20).pointSize == 20)
        #expect(resolver.nsFont(named: "unknown", size: 20).fontName == NSFont.systemFont(ofSize: 20).fontName)
    }

    @Test func aMissingFileFallsBackAndIsOnlyAskedOnce() {
        final class Counter: @unchecked Sendable {
            var count = 0
        }
        let counter = Counter()
        let resolver = HelpiiFontResolver.fontFiles { _ in
            counter.count += 1
            return URL(fileURLWithPath: "/nonexistent/Nothing.ttf")
        }
        #expect(resolver.ctFont(named: "Nothing", size: 12) == nil)
        #expect(resolver.ctFont(named: "Nothing", size: 13) == nil)
        #expect(counter.count == 1)
    }

    // "Register nothing globally": a font loaded from a file is usable at once and stays unregistered.
    @Test func fontFilesLoadWithoutRegistering() throws {
        let source = URL(fileURLWithPath: "/System/Library/Fonts/Monaco.ttf")
        try #require(FileManager.default.fileExists(atPath: source.path))
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("helpii-design-font-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let copy = directory.appendingPathComponent("Copy.ttf")
        try FileManager.default.copyItem(at: source, to: copy)

        let resolver = HelpiiFontResolver.fontFiles { name in name == "Copy" ? copy : nil }
        let font = try #require(resolver.ctFont(named: "Copy", size: 15))
        #expect(CTFontGetSize(font) == 15)
        #expect(CTFontCopyPostScriptName(font) as String == "Monaco")
        #expect(CTFontManagerGetScopeForURL(copy as CFURL) == .none)
    }

    @Test func environmentDefaultIsSystemOnly() {
        #expect(EnvironmentValues().helpiiFontResolver.ctFont(named: "anything", size: 12) == nil)
    }
}

@MainActor
@Suite struct TextInputAppearanceTests {
    // Editable fields touching the rect get dark appearance and colors, others are left alone, and the walk reaches
    // nested views whether or not the parent matched.
    @Test func walkRestylesEditableFieldsInTheRect() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        window.contentView = content

        let nearField = NSTextField(frame: CGRect(x: 10, y: 10, width: 50, height: 20))
        let farField = NSTextField(frame: CGRect(x: 300, y: 150, width: 50, height: 20))
        let label = NSTextField(labelWithString: "Label")
        label.frame = CGRect(x: 10, y: 40, width: 50, height: 20)
        let holder = NSView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let textView = NSTextView(frame: CGRect(x: 10, y: 70, width: 50, height: 20))
        holder.addSubview(textView)
        content.addSubview(nearField)
        content.addSubview(farField)
        content.addSubview(label)
        content.addSubview(holder)

        let foreground = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let insertion = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        let labelColor = label.textColor
        HelpiiTextInputAppearanceApplier.walk(
            content,
            intersecting: CGRect(x: 0, y: 0, width: 100, height: 100),
            foreground: foreground,
            insertionPoint: insertion
        )

        #expect(nearField.textColor == foreground)
        #expect(nearField.appearance?.name == .darkAqua)
        #expect(farField.textColor != foreground)
        #expect(farField.appearance == nil)
        #expect(label.textColor == labelColor)
        #expect(textView.textColor == foreground)
        #expect(textView.insertionPointColor == insertion)
        #expect(textView.appearance?.name == .darkAqua)
        #expect(textView.selectedTextAttributes[.foregroundColor] as? NSColor == foreground)
    }

    @Test func aNullRectMatchesEverything() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        window.contentView = content
        let farField = NSTextField(frame: CGRect(x: 300, y: 150, width: 50, height: 20))
        content.addSubview(farField)
        let foreground = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        HelpiiTextInputAppearanceApplier.walk(content, intersecting: .null, foreground: foreground, insertionPoint: foreground)
        #expect(farField.textColor == foreground)
    }

    // The anchor's frame grows by 8, and a nil insertion color falls back to the foreground.
    @Test func applyUsesTheAnchorFrameGrownByEight() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        window.contentView = content
        let anchor = NSView(frame: CGRect(x: 100, y: 100, width: 40, height: 20))
        let insideGrowth = NSTextView(frame: CGRect(x: 145, y: 100, width: 20, height: 20))
        let outsideGrowth = NSTextView(frame: CGRect(x: 149, y: 100, width: 20, height: 20))
        content.addSubview(anchor)
        content.addSubview(insideGrowth)
        content.addSubview(outsideGrowth)

        let foreground = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        HelpiiTextInputAppearanceApplier.apply(around: anchor, foreground: foreground, insertionPoint: nil)

        #expect(insideGrowth.textColor == foreground)
        #expect(insideGrowth.insertionPointColor == foreground)
        #expect(outsideGrowth.textColor != foreground)
    }
}

@MainActor
@Suite struct CursorViewTests {
    @Test func cursorRectViewNeverTakesClicks() {
        let view = HelpiiCursorRectNSView(cursor: .pointingHand)
        view.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        #expect(view.hitTest(CGPoint(x: 50, y: 50)) == nil)
    }
}
