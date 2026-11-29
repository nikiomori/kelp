import AppKit
import SwiftUI
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import BuiltinBrowser
@testable import BuiltinFiles
@testable import BuiltinGit
@testable import DesignKit
@testable import KelpKit

// Every control at its call sites follows the one standard of its kind: a toggle shows "on" as the chosen grey, a
// segmented choice is the grey pill that dips, a chrome menu is pressed while open, a filter field follows Text size.

@MainActor private func resolved(_ color: NSColor?, in view: NSView) -> CGColor? {
    var out: CGColor?
    view.effectiveAppearance.performAsCurrentDrawingAppearance { out = color?.cgColor }
    return out
}

extension OneAtATime {
    /// Every toggle in a bar shows "on" one way: the chosen grey under its glyph or words, in the label's colour, and
    /// VoiceOver hears a checkbox with its value. Browser's Design Mode, the diff's whitespace, a search's "Aa".
    @Test func aBarsTogglesShowOnAsTheChosenGrey() {
        defer {
            Motion.pinned = nil
            UserDefaults.standard.removeObject(forKey: "diff.ignoreSpace")
        }
        Motion.pinned = true   // fills change at once
        let browser = BrowserTab(uri: "about:blank", app: AppModel())
        let diff = DiffViewController(app: AppModel())
        diff.loadView()
        var options = false
        let caseToggle = TextToggle("Aa", tip: "Match Case") { options.toggle() }
        let rows: [(name: String, button: NSButton, turnOn: () -> Void)] = [
            ("Design Mode", browser.designButton, { browser.toggleDesign() }),
            ("Hide Whitespace", diff.spaceToggle, { diff.spaceToggle.performClick(nil) }),
            ("Match Case", caseToggle, { caseToggle.isOn = true })
        ]
        for row in rows {
            #expect(row.button.accessibilityRole() == .checkBox, "\(row.name)")
            #expect(row.button.layer?.backgroundColor == nil, "\(row.name) rests with no plate while off")
            row.turnOn()
            #expect(row.button.layer?.backgroundColor == resolved(.fillSelected, in: row.button), "\(row.name)")
            #expect(row.button.contentTintColor == .labelColor, "\(row.name)")
            #expect((row.button.accessibilityValue() as? NSNumber)?.boolValue == true, "\(row.name)")
            // The plate isn't a rest fill, so turning it on doesn't move the toggle in its bar.
            #expect((row.button as? PointerButton)?.restFill == nil, "\(row.name)")
        }
        #expect(diff.hidesSpace)
    }

    /// A segmented choice rests on the resting grey with the chosen one on the chosen grey, as the inspector's icons:
    /// no white raised thumb, no shadow. A press dips the segment pressed (its plate and its word), not the capsule
    /// or the other segments; one chosen from the keyboard or VoiceOver dips and springs back the same way.
    @Test func aSegmentedChoiceIsTheGreyPillAndItsPressedSegmentDips() {
        let segments = CapsuleSegments(labels: ["List", "Board", "Map"], name: "View")
        let window = onScreen(segments)
        defer { offScreen(window) }
        segments.selectedSegment = 0
        segments.frame = NSRect(origin: NSPoint(x: 10, y: 10), size: segments.intrinsicContentSize)
        segments.layoutSubtreeIfNeeded()
        #expect(segments.layer?.backgroundColor == resolved(.fillRest, in: segments))
        #expect(segments.thumb.layer?.backgroundColor == resolved(.fillSelected, in: segments))
        #expect(segments.thumb.layer?.shadowOpacity ?? 0 == 0)
        let rects = segments.segmentRects()
        /// Which segments have a part dipping now (a view over the segment with a press on it).
        func dipping() -> Set<Int> {
            Set(
                segments.subviews.filter { $0.layer?.animation(forKey: "press") != nil }.compactMap { part in
                    rects.firstIndex { $0.contains(NSPoint(x: part.frame.midX, y: part.frame.midY)) }
                })
        }
        // Held on the second segment: it dips, the capsule and the others don't.
        segments.mouseDown(with: mouse(.leftMouseDown, at: NSPoint(x: rects[1].midX, y: rects[1].midY), in: segments))
        #expect(segments.layer?.animation(forKey: "press") == nil)
        #expect(dipping() == [1])
        #expect(
            segments.subviews.compactMap { $0 as? NSTextField }.filter { $0.layer?.animation(forKey: "press") != nil }
                .map(\.stringValue) == ["Board"])
        segments.mouseUp(with: mouse(.leftMouseUp, at: NSPoint(x: rects[1].midX, y: rects[1].midY), in: segments))
        #expect(segments.selectedSegment == 1)
        // Chosen from the keyboard: the third segment bounces, its plate the chosen grey's.
        segments.subviews.forEach { $0.layer?.removeAllAnimations() }
        segments.choose(2)
        #expect(segments.selectedSegment == 2 && segments.layer?.animation(forKey: "press") == nil)
        #expect(segments.thumb.layer?.animation(forKey: "press") != nil)
        let words = segments.subviews.compactMap { $0 as? NSTextField }
        #expect(words.filter { $0.layer?.animation(forKey: "press") != nil }.map(\.stringValue) == ["Map"])
    }

    /// The diff's Split | Inline is the same segmented choice, its segments symbols that VoiceOver hears by name.
    @Test func theDiffsLayoutIsASegmentedChoiceOfSymbols() {
        let diff = DiffViewController(app: AppModel())
        diff.loadView()
        let layout = diff.layoutToggle
        #expect(layout.segmentCount == 2)
        #expect(layout.label(forSegment: 0) == String(localized: "Side by Side"))
        #expect(layout.label(forSegment: 1) == String(localized: "Inline"))
        #expect(layout.accessibilityRole() == .radioGroup)
    }

    /// The chrome's menu buttons are the standard menu button: borderless, in the row font, pressed while open. The
    /// diff's source, review and turn menus were bordered system pop-ups in the system's 13 pt.
    @Test func theChromesMenusAreStandardMenuButtons() {
        defer { TextSize.apply(nil) }
        TextSize.apply("larger")
        let diff = DiffViewController(app: AppModel())
        diff.loadView()
        let rows: [(name: String, menu: NSPopUpButton)] = [
            ("source", diff.source), ("review", diff.reviewPop), ("turn", diff.turnPop)
        ]
        for row in rows {
            let standard = row.menu as? PointerPopUpButton
            #expect(standard?.isStandard == true, "\(row.name)")
            #expect(!row.menu.isBordered, "\(row.name)")
            #expect(row.menu.font?.pointSize == NSFont.ui(TextSize.row).pointSize, "\(row.name)")
        }
    }

    /// A panel's filter field is the small one in the row font, which follows Text size: 1 pt over the system's
    /// small field at normal size, and more at Larger.
    @Test(arguments: [nil, "larger"] as [String?])
    func aPanelsFilterFieldFollowsTextSize(textSize: String?) {
        defer { TextSize.apply(nil) }
        TextSize.apply(textSize)
        let field = FilesPanel(app: AppModel()).search
        #expect(field.controlSize == .small)
        #expect(field.font?.pointSize == NSFont.ui(TextSize.row).pointSize)
        #expect((field.font?.pointSize ?? 0) > NSFont.systemFont(ofSize: NSFont.smallSystemFontSize).pointSize)
    }

    /// The start page's prompt shows that it has the keyboard as a field does: its box is ringed in the focus colour
    /// while the text has it, and not after.
    @Test func theStartPromptsBoxShowsFocus() {
        let prompt = StartPrompt(placeholder: "", accessibilityLabel: "Prompt")
        let other = NSTextField()
        let box = GroupCard(radius: Metrics.radiusLG, hairline: true)
        prompt.onFocus = { box.focused = $0 }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [], backing: .buffered, defer: true)
        let column = NSStackView(views: [prompt, other])
        window.contentView = column
        prompt.focus()
        box.updateLayer()
        #expect(box.focused && box.layer?.borderWidth == Metrics.strokeBold)
        window.makeFirstResponder(other)
        box.updateLayer()
        #expect(!box.focused && box.layer?.borderWidth == Metrics.hairline)
    }

    /// The title bar's search stays at the window's centre, at its full width: a long project name and path are cut
    /// short before it narrows or moves.
    @Test func theTitleBarsSearchStaysCentredWhileNamesAreCut() {
        _ = testHome
        let bar = WindowBar(app: AppModel(builtins: []))
        bar.frame = NSRect(x: 0, y: 0, width: 900, height: WindowBar.height)
        // Where the window puts the names: after the sidebar's toggle.
        bar.context.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: Metrics.toggleRoom).isActive = true
        // As the window holds it to its centre, here the bar's.
        bar.search.centerXAnchor.constraint(equalTo: bar.centerXAnchor).withPriority(WindowBar.centred).isActive = true
        bar.context.isHidden = false
        bar.name.stringValue = String(repeating: "a-very-long-project-name-", count: 4)
        bar.folder.title = String(repeating: "a-long-folder-", count: 6)
        bar.folder.isHidden = false
        bar.layoutSubtreeIfNeeded()
        #expect(abs(bar.search.frame.midX - bar.bounds.midX) < 1, "\(bar.search.frame)")
        #expect(bar.search.frame.width == WindowBar.searchWidest)   // nor does it narrow while a name can be cut
        #expect(
            bar.name.frame.width < bar.name.fittingSize.width || bar.folder.frame.width < bar.folder.fittingSize.width)
    }
}

/// An agent's version row offers what there is to do: Update only when a newer version is known, "Up to date" when
/// both are known and none is newer, and nothing while the versions are still read.
@MainActor @Test func anAgentsVersionRowOffersUpdateOnlyWhenThereIsOne() {
    let rows: [(version: String?, latest: String?, offer: AgentsSettings.Offer)] = [
        ("2.1.330", "2.1.332", .update),
        ("2.1.332", "2.1.332", .upToDate),
        ("2.1.340", "2.1.332", .upToDate),   // a build ahead of the registry isn't behind
        ("2.1.310", "2.1.304", .upToDate),   // compared as numbers, not text
        ("2.1.332", nil, .nothing),
        (nil, nil, .nothing)
    ]
    for row in rows {
        #expect(AgentsSettings.offer((row.version, row.latest)) == row.offer, "\(row)")
    }
}
