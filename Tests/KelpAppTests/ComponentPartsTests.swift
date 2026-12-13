import AppKit
import SwiftUI
import Testing

@testable import DesignKit
@testable import KelpKit

// The design system's shared parts: the state table every control follows, and the parts built on it.

@MainActor private func resolved(_ color: NSColor?, in view: NSView) -> CGColor? {
    var out: CGColor?
    view.effectiveAppearance.performAsCurrentDrawingAppearance { out = color?.cgColor }
    return out
}

/// The state table, row by row: a plate goes a step past its rest under the pointer and a step further held, an "on"
/// plate darkens to the pressed grey, and one that can't be used shows only its rest.
@MainActor @Test func everyControlFillsByOneTable() {
    let rows: [(rest: NSColor?, hovering: Bool, pressed: Bool, enabled: Bool, fill: NSColor?)] = [
        (nil, false, false, true, nil),
        (nil, true, false, true, .fillHover),
        (nil, true, true, true, .fillSelected),
        (nil, true, true, false, nil),
        (.fillRest, false, false, true, .fillRest),
        (.fillRest, true, false, true, .fillHover),
        (.fillRest, false, true, true, .fillSelected),
        (.fillRest, true, false, false, .fillRest),
        (.fillSelected, true, false, true, .fillPressed),
        (.fillSelected, false, true, true, .fillPressed)
    ]
    for row in rows {
        let fill = NSColor.controlFill(
            rest: row.rest, hovering: row.hovering, pressed: row.pressed, enabled: row.enabled)
        #expect(fill === row.fill, "\(row)")
    }
    let labels: [(on: Bool, enabled: Bool, color: NSColor)] = [
        (false, true, .secondaryLabelColor), (true, true, .labelColor), (true, false, .tertiaryLabelColor)
    ]
    for row in labels { #expect(NSColor.controlLabel(on: row.on, enabled: row.enabled) == row.color, "\(row)") }
}

extension OneAtATime {
    /// A hover plate comes in over `fast` and goes faster, in AppKit and SwiftUI alike; under Reduce Motion it just
    /// shows and goes.
    @Test func aHoverPlateGoesFasterThanItComes() {
        defer { Motion.pinned = nil }
        Motion.pinned = false
        #expect(Motion.hoverFade(true) == Motion.fast && Motion.hoverFade(false) < Motion.hoverFade(true))
        #expect(Animation.hover(true) != nil && Animation.hover(true) != Animation.hover(false))
        Motion.pinned = true
        #expect(Motion.hoverFade(true) == 0 && Motion.hoverFade(false) == 0)
        #expect(Animation.hover(true) == nil && Animation.hover(false) == nil)
    }

    /// An icon button that toggles rests on the chosen grey with its glyph in the label's colour while it's on, and is a
    /// checkbox to VoiceOver with its value. Turning it on doesn't move it in its bar. A plain one stays a button.
    @Test func anIconButtonThatTogglesShowsItsStateAndStaysPut() {
        defer { Motion.pinned = nil }
        Motion.pinned = true   // fills change at once
        let rows: [(isOn: Bool?, value: Int?, tint: NSColor, fill: NSColor?)] = [
            (nil, nil, .secondaryLabelColor, nil),
            (false, 0, .secondaryLabelColor, nil),
            (true, 1, .labelColor, .fillSelected)
        ]
        for row in rows {
            let button = IconButton(.symbol("repeat"), tip: "Loop") {}
            button.linesUpDrawn = true
            button.frame = NSRect(origin: .zero, size: button.plateSize)
            let insets = button.alignmentRectInsets
            button.isOn = row.isOn
            #expect((button.accessibilityRole() == .checkBox) == (row.isOn != nil), "\(row)")
            #expect(button.accessibilityValue() as? Int == row.value, "\(row)")
            #expect(button.contentTintColor == row.tint, "\(row)")
            #expect(button.layer?.backgroundColor == resolved(row.fill, in: button), "\(row)")
            #expect(button.alignmentRectInsets.left == insets.left && button.alignmentRectInsets.right == insets.right)
        }
    }

    /// The chrome's menu button, in its standard look, shows the pressed grey while its menu is open and doesn't dip;
    /// its title follows Text size. Without it, nothing changes: the grey comes only under the pointer.
    @Test func aStandardMenuButtonIsPressedWhileItsMenuIsOpen() {
        defer {
            Motion.pinned = nil
            TextSize.apply(nil)
        }
        Motion.pinned = false
        for standard in [false, true] {
            let button = PointerPopUpButton()
            button.isStandard = standard
            button.menuOpen = true
            let pressed = standard ? resolved(.fillSelected, in: button) : nil
            #expect(button.layer?.backgroundColor == pressed, "standard: \(standard)")
            #expect(button.layer?.animation(forKey: "press") == nil)   // no dip
            button.menuOpen = false
            #expect(button.layer?.backgroundColor == nil)
        }
        let normal = PointerPopUpButton()
        normal.isStandard = true
        TextSize.apply("larger")
        let larger = PointerPopUpButton()
        larger.isStandard = true
        #expect((larger.font?.pointSize ?? 0) > (normal.font?.pointSize ?? 0))
    }

    /// A choice card rests on the resting grey, on the chosen grey when it's the one picked, fades when it can't be
    /// picked, and Space chooses it, as a button.
    @Test func aChoiceCardShowsItsStatesAndChoosesFromTheKeyboard() throws {
        defer { Motion.pinned = nil }
        Motion.pinned = true
        var chosen = 0
        let card = ChoiceCard()
        card.onClick = { chosen += 1 }
        #expect(card.layer?.backgroundColor == resolved(.fillRest, in: card))
        #expect(card.accessibilityRole() == .button)
        card.isSelected = true
        #expect(card.layer?.backgroundColor == resolved(.fillSelected, in: card) && card.isAccessibilitySelected())
        card.isSelected = false
        #expect(card.layer?.backgroundColor == resolved(.fillRest, in: card) && !card.isAccessibilitySelected())
        let space = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        card.keyDown(with: space)
        #expect(chosen == 1)
        card.isEnabled = false
        card.keyDown(with: space)
        #expect(chosen == 1 && card.alphaValue == Metrics.unavailable)
        card.isEnabled = true
        #expect(card.alphaValue == 1)
    }

    /// A filter field is small and in the row font, which follows Text size, and filters as it's typed in.
    @Test func aFilterFieldFollowsTheTextSize() {
        defer { TextSize.apply(nil) }
        let normal = NSSearchField.filter(placeholder: "Filter")
        #expect(normal.controlSize == .small && normal.sendsSearchStringImmediately)
        #expect(normal.placeholderString == "Filter")
        TextSize.apply("larger")
        #expect((NSSearchField.filter(placeholder: "Filter").font?.pointSize ?? 0) > (normal.font?.pointSize ?? 0))
    }

    /// A popover doesn't animate under Reduce Motion, closes at a click outside unless asked otherwise, and holds a view
    /// in from its edges.
    @Test func aPopoverFollowsReduceMotionAndHoldsItsViewInset() throws {
        defer { Motion.pinned = nil }
        for reduced in [false, true] {
            Motion.pinned = reduced
            #expect(Popover.make(NSViewController()).animates == !reduced)
        }
        #expect(Popover.make(NSViewController()).behavior == .transient)
        #expect(Popover.make(NSView(), behavior: .semitransient).behavior == .semitransient)
        let content = NSView()
        content.widthAnchor.constraint(equalToConstant: Metrics.popoverWidth).isActive = true
        let popover = Popover.make(content)
        let holder = try #require(popover.contentViewController?.view)
        holder.frame = NSRect(origin: .zero, size: holder.fittingSize)
        holder.layoutSubtreeIfNeeded()
        #expect(content.frame.minX == Metrics.popoverInset)
        #expect(holder.frame.width == Metrics.popoverWidth + 2 * Metrics.popoverInset)
    }

    /// The status bar is 24 pt with its hairline on top, and grows with Text size, as the other bars do.
    @Test func aStatusBarHasItsLineOnTop() throws {
        defer { TextSize.apply(nil) }
        let bar = Bar.status([NSTextField(labelWithString: "Ln 1, Col 1")])
        bar.frame = NSRect(x: 0, y: 0, width: 300, height: bar.fittingSize.height)
        bar.layoutSubtreeIfNeeded()
        let line = try #require(bar.subviews.first { ($0 as? NSBox)?.boxType == .separator })
        // A bar's y runs up: the line is at the top.
        #expect(line.alignmentRect(forFrame: line.frame).maxY == bar.bounds.maxY)
        #expect(bar.stack.frame.height == Metrics.statusBar)
        TextSize.apply("larger")
        #expect(Bar.status([]).fittingSize.height > bar.fittingSize.height)
    }

    /// A count is grey digits with no capsule under them: a section's the quieter grey, a badge's a size smaller and a
    /// step darker. Past 99 any count reads "99+".
    @Test func countsReadAlikeInEveryCapsule() throws {
        let section = CountCapsule(), badge = CountCapsule(.badge)
        for capsule in [section, badge] { capsule.text = "3" }
        #expect(badge.fittingSize.height < section.fittingSize.height)
        func digits(_ capsule: CountCapsule) -> NSColor? { (capsule.subviews.first as? NSTextField)?.textColor }
        #expect(digits(section) == .tertiaryLabelColor && digits(badge) == .secondaryLabelColor)
        #expect(section.layer?.backgroundColor == nil && badge.layer?.backgroundColor == nil)
        for (count, text) in [(0, "0"), (99, "99"), (100, "99+"), (1500, "99+")] {
            #expect(CountCapsule.text(count) == text)
        }
    }

    /// The changed dot is 6 pt and grows with Text size.
    @Test func aDotGrowsWithTheText() {
        defer { TextSize.apply(nil) }
        let normal = Dot().intrinsicContentSize
        #expect(normal.width == normal.height)
        TextSize.apply("larger")
        #expect(Dot().intrinsicContentSize.width > normal.width)
    }
}

/// An icon button's glyph is sized by where it stands, and its square stays 22 pt whatever the size.
@MainActor @Test(arguments: IconButton.Size.allCases)
func anIconButtonKeepsItsSquareAtEveryGlyphSize(size: IconButton.Size) {
    let button = IconButton(.symbol("sidebar.left"), tip: "Sidebar") {}
    button.size = size
    #expect(button.symbolConfiguration == .chrome(size.point))
    #expect(button.plateSize == NSSize(width: Metrics.iconButton, height: Metrics.iconButton))
}

/// SwiftUI's icon button is the same 22 pt square at every glyph size, and shows its symbol alone even when its label
/// has words.
@MainActor @Test(arguments: IconButton.Size.allCases)
func aSwiftUIIconButtonIsASquare(size: IconButton.Size) {
    let square = NSSize(width: Metrics.control, height: Metrics.control)
    let bare = NSHostingView(
        rootView: Button {
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .buttonStyle(IconButtonStyle("More Actions", size: size)))
    let worded = NSHostingView(
        rootView: Button("Reveal in Finder", systemImage: "folder") {}
            .buttonStyle(IconButtonStyle("Reveal in Finder", size: size)))
    #expect(bare.fittingSize == square && worded.fittingSize == square)
}

/// A primary button is the system's prominent push button: the primary tint on macOS 26, the accent bezel before it.
@MainActor @Test func aPrimaryButtonIsProminent() {
    let button = NSButton(title: "Run", target: nil, action: nil)
    #expect(NSButton.primary(button) === button && button.bezelStyle == .push)
    if #available(macOS 26, *) {
        #expect(button.tintProminence == .primary)
    } else {
        #expect(button.bezelColor == .controlAccentColor)
    }
}

/// A focus ring on a pressable plate follows the plate: a capsule's ring is a capsule, not a square round it.
@MainActor @Test func aButtonsFocusRingFollowsItsPlate() throws {
    let button = PointerButton(title: "main") {}
    button.radius = nil   // a capsule
    button.frame = NSRect(x: 0, y: 0, width: 60, height: 22)
    button.layout()
    #expect(button.focusRingMaskBounds == button.bounds)
    let rep = try #require(
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 60, pixelsHigh: 22, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    button.drawFocusRingMask()
    NSGraphicsContext.restoreGraphicsState()
    #expect((rep.colorAt(x: 1, y: 1)?.alphaComponent ?? 1) == 0)   // the corner is outside the capsule
    #expect((rep.colorAt(x: 30, y: 11)?.alphaComponent ?? 0) > 0)
}

/// A git letter stands in one column whatever the letter, so the names after it line up, and VoiceOver hears its
/// word, in its letter's colour.
@MainActor
@Test(arguments: [("M", "Modified"), ("A", "Added"), ("D", "Deleted"), ("!", "Conflicted"), ("U", "Untracked")])
func aGitLetterKeepsItsColumn(letter: String, word: String) {
    let mark = GitLetter(letter)
    let row = NSStackView(views: [mark, NSTextField(labelWithString: "README.md")])
    row.layoutSubtreeIfNeeded()
    #expect(mark.alignmentRect(forFrame: mark.frame).width == Metrics.letterColumn)
    #expect(mark.accessibilityLabel() == word && mark.textColor == .gitLetter(letter))
}

/// A key hint's digits are all one width, so a column of hints (the switcher's ⌘1…⌘9) lines up.
@MainActor @Test func keyHintsLineUp() {
    #expect(NSTextField.keyHint("⌘1").fittingSize.width == NSTextField.keyHint("⌘8").fittingSize.width)
    #expect(NSTextField.keyHint("⌘1").contentCompressionResistancePriority(for: .horizontal) == .required)
}

/// A check's mark says its state in words, spins only while it runs, and is red only when it failed.
@MainActor @Test(arguments: CheckMark.State.allCases)
func aCheckMarkSaysItsState(state: CheckMark.State) {
    let mark = CheckMark(state)
    let words: [CheckMark.State: String] = [.passed: "Passed", .failed: "Failed", .running: "Running"]
    #expect(mark.accessibilityLabel() == words[state] && mark.accessibilityRole() == .image)
    let ring = mark.subviews.first { $0 is StatusMark }, image = mark.subviews.first { $0 is NSImageView }
    #expect(ring?.isHidden == (state != .running) && image?.isHidden == (state == .running))
    if state != .running {
        #expect((image as? NSImageView)?.contentTintColor == (state == .failed ? .systemRed : .secondaryLabelColor))
    }
}

/// A segment can show a symbol in place of its word: it is as wide as the symbol, VoiceOver still hears the word, its
/// symbol takes the chosen word's colour, and taking the symbol away brings the word back.
@MainActor @Test func aSegmentCanShowASymbol() throws {
    let control = CapsuleSegments(labels: ["Side by Side", "Inline"], name: "Layout")
    control.selectedSegment = 0
    let worded = control.intrinsicContentSize.width
    let symbol = NSImage.symbol("rectangle.split.2x1")
    control.setImage(symbol, forSegment: 0)
    #expect(control.intrinsicContentSize.width < worded)
    let segments = try #require(control.accessibilityChildren() as? [NSAccessibilityElement])
    #expect(segments.map { $0.accessibilityLabel() } == ["Side by Side", "Inline"])
    let shown = control.subviews.compactMap { $0 as? NSImageView }.filter { !$0.isHidden }
    #expect(shown.count == 1 && shown.first?.image === symbol && shown.first?.contentTintColor == .labelColor)
    control.selectedSegment = 1
    #expect(shown.first?.contentTintColor == .secondaryLabelColor)
    control.setImage(nil, forSegment: 0)
    #expect(control.intrinsicContentSize.width == worded)
    #expect(control.subviews.compactMap { $0 as? NSImageView }.allSatisfy { $0.isHidden })
}

/// A group card is a block on the resting grey with continuous corners and a hairline only where asked (the start
/// page), and it never answers the pointer.
@MainActor @Test(arguments: [false, true])
func aGroupCardRestsAndNeverHovers(hairline: Bool) {
    let card = GroupCard(hairline: hairline)
    card.updateLayer()
    #expect(card.layer?.backgroundColor == resolved(.fillRest, in: card))
    #expect(card.layer?.cornerCurve == .continuous && card.layer?.cornerRadius == Metrics.radiusMD)
    #expect(card.layer?.borderWidth == (hairline ? Metrics.hairline : 0))
    card.updateTrackingAreas()
    #expect(card.trackingAreas.isEmpty)
}

/// A pointer area comes with the view, over its visible rect, and stays the only one when AppKit asks again (a scroll
/// or a move calls `updateTrackingAreas`); a Dock-strip control's follows the pointer while Kelp is behind.
@MainActor @Test func aPointerAreaComesWithTheViewAndStaysOne() {
    let rows: [(view: NSView, active: NSTrackingArea.Options)] = [
        (PointerButton(), .activeInActiveApp), (PointerControl(), .activeInActiveApp),
        (PointerPopUpButton(), .activeInActiveApp), (ListRowView(tracking: .activeAlways), .activeAlways)
    ]
    for row in rows {
        for _ in 0..<2 {
            let mine = row.view.trackingAreas.filter { $0.owner === row.view }
            #expect(mine.count == 1)
            #expect(mine.allSatisfy { $0.options.isSuperset(of: [.mouseEnteredAndExited, .inVisibleRect, row.active]) })
            row.view.updateTrackingAreas()
        }
    }
    let strip = PointerControl()
    strip.tracksAlways = true
    #expect(strip.trackingAreas.count == 1 && strip.trackingAreas.first?.options.contains(.activeAlways) == true)
}

/// A column puts its views one under another, `spacing` apart, on their leading edges.
@MainActor @Test func aColumnLinesItsViewsUpOnTheLeadingEdge() {
    let views = [NSSize(width: 40, height: 10), NSSize(width: 20, height: 20)].map { size in
        let view = NSView()
        view.widthAnchor.constraint(equalToConstant: size.width).isActive = true
        view.heightAnchor.constraint(equalToConstant: size.height).isActive = true
        return view
    }
    let column = NSStackView.column(views, spacing: 3)
    column.frame.size = column.fittingSize
    column.layoutSubtreeIfNeeded()
    #expect(column.frame.size == NSSize(width: 40, height: 33))
    #expect(views.allSatisfy { $0.frame.minX == 0 })
    let (first, second) = (views[0].frame, views[1].frame)
    #expect(column.isFlipped ? second.minY - first.maxY == 3 : first.minY - second.maxY == 3)
}

/// Off screen a slide just moves the constraint, and says when it's done (the breadcrumbs hide then).
@MainActor @Test func aSlideOffScreenMovesAtOnce() async {
    let view = NSView()
    let height = view.heightAnchor.constraint(equalToConstant: 0)
    height.isActive = true
    await withCheckedContinuation { done in height.slide(to: 24, in: view) { done.resume() } }
    #expect(height.constant == 24)
}

/// A row asks again where the pointer is each time its list scrolls (a scroll under a still pointer sent no exit), and
/// a view outside a scroll view has nothing to watch.
@MainActor @Test(arguments: [(inList: true, scrolls: 2, heard: 2), (true, 0, 0), (false, 2, 0)])
func aListsScrollRechecksTheRowsInIt(inList: Bool, scrolls: Int, heard: Int) {
    final class Count { var calls = 0 }
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 100, height: 50))
    scroll.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 500))
    let row = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
    if inList { scroll.documentView?.addSubview(row) }
    let count = Count()
    let watch = row.watchScroll { count.calls += 1 }
    defer { watch.map(NotificationCenter.default.removeObserver) }
    for step in 0..<scrolls { scroll.contentView.scroll(to: NSPoint(x: 0, y: 10 * (step + 1))) }
    #expect((watch != nil) == inList)
    #expect(count.calls == heard)
}
