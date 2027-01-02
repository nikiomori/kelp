import AppKit
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import BuiltinFiles
@testable import DesignKit
@_spi(Window) @testable import KelpKit

// Controls where they're used: a segmented choice dips where it's pressed, a filter field follows Text size.

extension OneAtATime {
    /// A press on a segmented choice dips the segment pressed (its plate and its word), not the capsule
    /// or the other segments; one chosen from the keyboard or VoiceOver dips and springs back the same way.
    @Test func onlyThePressedSegmentOfAChoiceDips() {
        let segments = CapsuleSegments(labels: ["List", "Board", "Map"], name: "View")
        let window = onScreen(segments)
        defer { offScreen(window) }
        segments.selectedSegment = 0
        segments.frame = NSRect(origin: NSPoint(x: 10, y: 10), size: segments.intrinsicContentSize)
        segments.layoutSubtreeIfNeeded()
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
        let box = FieldBox()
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

/// A row's checkbox is the one AppKit makes for `checkboxWithTitle`, which it makes slowly.
@MainActor @Test func aRowsCheckboxIsAppKitsOwn() throws {
    func picture(_ box: NSButton, _ state: NSControl.StateValue) throws -> Data {
        box.allowsMixedState = true
        box.state = state
        box.frame.size = box.intrinsicContentSize
        let picture = try #require(box.bitmapImageRepForCachingDisplay(in: box.bounds))
        box.cacheDisplay(in: box.bounds, to: picture)
        return try #require(picture.tiffRepresentation)
    }
    var pictures: Set<Data> = []
    for state in [NSControl.StateValue.off, .on, .mixed] {
        let own = try picture(NSButton(checkboxWithTitle: "", target: nil, action: nil), state)
        #expect(try picture(.checkbox(), state) == own, "\(state)")
        pictures.insert(own)
    }
    #expect(pictures.count == 3)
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
