import AppKit
import Core
import DesignKit
import SwiftUI
import Testing

@testable import BuiltinFiles
@testable import EditorKit
@testable import KelpApp
@testable import KelpKit

/// A model with every built-in's settings, for Settings' screens drawn in a window.
@MainActor private func settingsModel() -> AppModel {
    _ = testHome
    _ = NSApplication.shared
    let m = AppModel(builtins: Builtins.all)
    m.extensions.reload()
    return m
}

/// `view` laid out in a window `width` wide, as Settings shows it.
@MainActor private func laidOut(_ view: some View, width: CGFloat = 700) -> NSHostingView<AnyView> {
    let host = NSHostingView(rootView: AnyView(view.frame(width: width, height: 600)))
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: width, height: 600), styleMask: [.borderless], backing: .buffered,
        defer: false)
    window.contentView = host
    settle(host)
    return host
}

/// Lays `host` out, then again a turn later, when a representable's size has settled.
@MainActor private func settle(_ host: NSView) {
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    host.layoutSubtreeIfNeeded()
}

@MainActor private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
    ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
}

/// A row whose control sits beside its title is one line: no taller than a number's row, whose field and stepper are
/// centred on the title. Segments and a text field, aligned by baseline, hung under the title or pushed it up.
@MainActor @Test(arguments: ["segments", "text"])
func aRowsControlSitsBesideItsTitle(kind: String) throws {
    let rows = [
        "segments": SettingSpec(
            key: "test.awake", title: "Keep Mac awake", type: .enum, help: "When.", options: ["a", "b", "c"],
            look: .segments),
        "text": SettingSpec(key: "test.prefix", title: "Branch prefix", type: .string, help: "Before a branch’s name.")
    ]
    let spec = try #require(rows[kind])
    let m = settingsModel()
    func height(_ spec: SettingSpec) throws -> CGFloat {
        let form = laidOut(Form { SettingRow(spec: spec) }.formStyle(.grouped).environment(m))
        return try #require(views(NSScrollView.self, in: form).first?.documentView).frame.height
    }
    let number = SettingSpec(key: "test.size", title: "Font size", type: .number, help: "In points.")
    #expect(try height(spec) <= height(number))
}

/// Settings › Editor's sample shows every line whole inside its card, clipped to the card's corners, with no line
/// marked as the cursor's: nobody types there. Its last line hung below the card, and the cursor's tick showed at its
/// corner. With scrollers that take room (Show scroll bars: Always, a Mac with a mouse), the long line's scroller adds
/// its height: it covered the last line.
@MainActor @Test(arguments: [NSScroller.Style.overlay, .legacy])
func theEditorSampleFitsItsCard(scrollers: NSScroller.Style) throws {
    let m = settingsModel()
    let card = laidOut(EditorSample.card().environment(m))
    let scroll = try #require(views(EditorScrollView.self, in: card).first)
    scroll.scrollerStyle = scrollers
    card.rootView = AnyView(EditorSample.card().environment(m).frame(width: 700, height: 600))   // measured again
    settle(card)
    let text = try #require(scroll.documentView as? EditorTextView)
    let (lm, tc) = (try #require(text.layoutManager), try #require(text.textContainer))
    lm.ensureLayout(for: tc)
    #expect(lm.usedRect(for: tc).height + 2 * text.textContainerInset.height <= scroll.contentView.bounds.height)
    #expect(scroll.layer?.masksToBounds == true && (scroll.layer?.cornerRadius ?? 0) > 0)
    #expect(!scroll.marks.ticks.contains { $0.form == .line })
    // The first line, where the cursor is, has the page's colour at its left edge, as the second line does.
    let picture = try #require(text.bitmapImageRepForCachingDisplay(in: text.bounds))
    text.cacheDisplay(in: text.bounds, to: picture)
    let scale = CGFloat(picture.pixelsWide) / text.bounds.width
    func edge(ofLineAt char: Int) -> NSColor? {
        let line = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: char), effectiveRange: nil)
        return picture.colorAt(x: 1, y: Int((line.midY + text.textContainerOrigin.y) * scale))
    }
    let second = (text.string as NSString).range(of: "\n").location + 1
    #expect(edge(ofLineAt: 0) == edge(ofLineAt: second))
}

/// Settings › Extensions' Installed | Library switch is part of the form: it scrolls with the cards and keeps to their
/// margin, which grows with the window. Over the form, it stayed at the window's edge while the cards moved in.
@MainActor @Test func theExtensionsSwitchKeepsToTheCards() throws {
    let m = settingsModel()
    func place(width: CGFloat) throws -> (inForm: Bool, x: CGFloat) {
        let screen = laidOut(ExtensionsSettings().environment(m), width: width)
        let switcher = try #require(views(CapsuleSegments.self, in: screen).first)
        let form = try #require(views(NSScrollView.self, in: screen).first?.documentView)
        return (switcher.isDescendant(of: form), switcher.convert(switcher.bounds, to: screen).minX)
    }
    let (narrow, wide) = (try place(width: 700), try place(width: 1100))
    #expect(narrow.inForm && wide.inForm)
    #expect(wide.x > narrow.x)
}

/// Settings › Profiles' text fields (Name, Commit name, Commit email) are bordered, as Settings' text rows are:
/// borderless, they read as fixed text.
@MainActor @Test func profilesFieldsAreBordered() {
    let m = settingsModel()
    let fields = views(NSTextField.self, in: laidOut(ProfilesSettings().environment(m))).filter(\.isEditable)
    #expect(fields.count == 3)
    #expect(fields.allSatisfy { $0.isBezeled && $0.bezelStyle == .roundedBezel })
}
