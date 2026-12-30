import AppKit
import Core
import SwiftUI
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import DesignKit
@testable import KelpKit

// The light on a working chat's name: always somewhere on the words, as wide on a short name as on a long one, brighter
// than the ink, and standing still on the left of the name under Reduce Motion.

/// A name's colour as it is drawn now, in the name's own look.
@MainActor func drawnInk(_ field: NSTextField) -> NSColor? {
    var ink: NSColor?
    field.effectiveAppearance.performAsCurrentDrawingAppearance { ink = field.textColor?.usingColorSpace(.sRGB) }
    return ink
}

/// A field holding `name`, `width` points wide, with the light laid over it.
@MainActor private func lit(_ name: String, width: CGFloat = 300, appearance: NSAppearance.Name = .darkAqua)
    -> (NSTextField, CAGradientLayer)?
{
    let field = NSTextField(labelWithString: name)
    field.font = .ui(TextSize.row)
    field.appearance = NSAppearance(named: appearance)
    field.frame = CGRect(x: 0, y: 0, width: width, height: 16)
    field.shimmer(true)
    guard let lights = field.layer?.mask?.sublayers?.first as? CAGradientLayer else { return nil }
    return (field, lights)
}

/// Where the middle of each light stands, in the field's points, once the pass is `phase` (0…1) of the way through.
@MainActor private func lightsAt(_ phase: Double, _ lights: CAGradientLayer) -> [CGFloat] {
    let pass = lights.animation(forKey: "shimmer") as? CABasicAnimation
    let moved = (pass?.toValue as? CGFloat ?? 0) * phase + lights.transform.m41
    let full = (lights.colors as? [CGColor] ?? []).map { $0.alpha == 1 }
    let peaks = (lights.locations ?? []).enumerated().filter { full[$0.offset] }.map {
        CGFloat($0.element.doubleValue)
    }
    let start = lights.position.x - lights.bounds.width * lights.anchorPoint.x   // untransformed
    return peaks.map { start + $0 * lights.bounds.width + moved }
}

/// The words' span in the field: past the cell's inset, cut short at the field's end.
@MainActor private func words(_ field: NSTextField) -> ClosedRange<CGFloat> {
    2...(2 + min(field.attributedStringValue.size().width, field.bounds.width - 4))
}

extension OneAtATime {
    /// At any moment of a pass a light stands on the words, on a short name, a long one and one cut short. Today's
    /// pass left the name dark for about a third of it.
    @Test(arguments: [("Fix", 300), ("Fix login redirect", 300), ("Sidebar status column for every chat", 120)])
    func aGlanceAlwaysFindsALightOnAWorkingName(_ row: (String, CGFloat)) throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let (field, lights) = try #require(lit(row.0, width: row.1))
        let span = words(field)
        for step in 0...20 {
            let phase = Double(step) / 20
            #expect(lightsAt(phase, lights).contains { span.contains($0) }, "no light on \(row.0) at \(phase)")
        }
        // The pass ends where it began, one name further on, so it repeats without a jump.
        #expect(Set(lightsAt(0, lights).filter(span.contains)) == Set(lightsAt(1, lights).filter(span.contains)))
    }

    /// The light is as wide on a long name as on another long one, and never wider than the name.
    @Test func theLightIsTheSameWidthOnAnyName() throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let width = { (name: String) throws -> CGFloat in
            let (_, lights) = try #require(lit(name))
            let stops = (lights.locations ?? []).map { CGFloat($0.doubleValue) }
            let dark = try #require((lights.colors as? [CGColor])?.firstIndex { $0.alpha == 0 })
            return (stops[dark] - stops[0]) * lights.frame.width * 2
        }
        let short = try width("Fix"), long = try width("Fix login redirect"),
            longer = try width("Sidebar status column")
        #expect(abs(long - longer) < 0.01)
        #expect(short < long && short <= "Fix".size(withAttributes: [.font: NSFont.ui(TextSize.row)]).width)
    }

    /// The light crosses a short name and a long one at one pace: a pass per name made a long name race and a short
    /// one crawl.
    @Test(arguments: ["Fix", "Fix login redirect", "Sidebar status column for every chat"])
    func theLightMovesAtOnePaceOnAnyName(_ name: String) throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let (_, lights) = try #require(lit(name))
        let pass = try #require(lights.animation(forKey: "shimmer") as? CABasicAnimation)
        let distance = try #require(pass.toValue as? CGFloat)
        #expect(abs(distance / CGFloat(pass.duration) - Motion.lightPace) < 0.001)
    }

    /// Under Reduce Motion nothing moves, and the light stands on the left part of the name.
    @Test func underReduceMotionTheLightStandsOnTheLeftOfTheName() throws {
        Motion.pinned = true
        defer { Motion.pinned = nil }
        let (field, lights) = try #require(lit("Fix login redirect"))
        #expect(lights.animation(forKey: "shimmer") == nil)
        let span = words(field), left = span.lowerBound...(span.lowerBound + (span.upperBound - span.lowerBound) / 2)
        #expect(lightsAt(0, lights).contains { left.contains($0) })
    }

    /// A working name is drawn a step brighter than the ink, white on a dark ground and black on a light one, so its
    /// light outshines the names around it. The ink's own alpha stays.
    @Test(
        arguments: [
            (NSAppearance.Name.darkAqua, NSColor.white), (.aqua, .black)
        ] as [(NSAppearance.Name, NSColor)])
    func aWorkingNameIsDrawnBrighterThanTheInk(_ row: (NSAppearance.Name, NSColor)) throws {
        let (field, _) = try #require(lit("Fix login redirect", appearance: row.0))
        for ink in [NSColor.labelColor, .secondaryLabelColor] {
            var alpha: CGFloat = 0
            field.effectiveAppearance.performAsCurrentDrawingAppearance { alpha = ink.cgColor.alpha }
            field.textColor = field.lit(ink)
            let shown = drawnInk(field), want = row.1.usingColorSpace(.sRGB)
            #expect(shown?.redComponent == want?.redComponent && shown?.alphaComponent == alpha)
        }
    }

    /// The name is read wherever the light is, and the light is seen: between the lights the letters stand out from the
    /// ground by 4:1 at least, and in a light's middle by three times more, or less, than that. A name follows its
    /// ground when that changes.
    @Test(arguments: [false, true]) func aWorkingNameIsReadAndItsLightSeen(quiet: Bool) throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let (field, lights) = try #require(lit("Sidebar status column"))
        let mask = try #require(field.layer?.mask)
        // What shows of the letters between the lights and in a light's middle: the light lies over the rest.
        let shown = { () throws -> (rest: CGFloat, light: CGFloat) in
            let under = mask.backgroundColor?.alpha ?? 0, colors = try #require(lights.colors as? [CGColor])
            let over = { (stop: Int) in
                let ink = colors[stop].alpha * CGFloat(lights.opacity)
                return ink + under * (1 - ink)
            }
            return (over(3), over(0))
        }
        // `letters` and `ground` are greys, 0…1.
        let contrast = { (ink: CGFloat, letters: CGFloat, ground: CGFloat) -> CGFloat in
            let light = [letters * ink + ground * (1 - ink), ground].map { pow(($0 + 0.055) / 1.055, 2.4) + 0.05 }
            return light.max()! / light.min()!
        }
        for (look, letters, ground) in [(NSAppearance.Name.darkAqua, 1.0, 0.12), (.aqua, 0, 0.92)] {
            field.appearance = NSAppearance(named: look)
            field.shimmer(true, quiet: quiet)
            let ink = try shown()
            let rest = contrast(ink.rest, letters, ground), light = contrast(ink.light, letters, ground)
            #expect(rest >= 4, "\(look.rawValue)")
            #expect(max(rest, light) / min(rest, light) >= (quiet ? 1.8 : 3), "\(look.rawValue)")
        }
    }

    /// A glint leaves a blue name whole: on a dark ground a pale copy of the words lies over them, shown only in the
    /// light, and on a light one the light pales the words themselves. Both cross at the working light's pace, and a
    /// name follows its ground when that changes.
    @Test func aGlintCrossesANameThatStaysWhole() throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let field = NSTextField(labelWithString: "Test suite and CI speed")
        field.font = .ui(TextSize.row)
        field.frame = CGRect(x: 0, y: 0, width: 300, height: 16)
        field.appearance = NSAppearance(named: .darkAqua)
        field.shimmer(true, glint: true)
        for dark in [true, false, true] {
            field.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            field.refitShimmer()
            let copy = field.glintCopy
            #expect((copy != nil) == dark && (field.layer?.mask == nil) == dark)
            let mask = try #require((copy ?? field).layer?.mask)
            let lights = try #require(mask.sublayers?.first as? CAGradientLayer)
            let inks = try #require(lights.colors as? [CGColor]).map(\.alpha)
            let between = inks[3], middle = inks[0]
            if let copy {
                #expect(copy.stringValue == field.stringValue && copy.font == field.font && copy.frame == field.bounds)
                #expect(mask.backgroundColor?.alpha == 0 && between == 0 && middle == 1)
                #expect(copy.hitTest(.zero) == nil && !copy.isAccessibilityElement())
            } else {
                #expect(between == 1 && middle < 0.5)
            }
            let pass = try #require(lights.animation(forKey: "shimmer") as? CABasicAnimation)
            #expect(try abs(#require(pass.toValue as? CGFloat) / CGFloat(pass.duration) - Motion.lightPace) < 0.001)
        }
        let copy = field.glintCopy
        field.refitShimmer()
        #expect(field.glintCopy === copy)   // laid out again, it isn't made again
        field.shimmer(true)
        #expect(field.glintCopy == nil && field.layer?.mask != nil)
        field.shimmer(false)
        #expect(field.glintCopy == nil && field.layer?.mask == nil)
    }

    /// The glint lies over the words whichever came first: AppKit draws a label's words in a view inside the label,
    /// made when it first shows.
    @Test(arguments: [true, false]) func aGlintLiesOverTheWords(shownFirst: Bool) throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 300, height: 40), styleMask: [], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .darkAqua)
        let field = NSTextField(labelWithString: "Test suite and CI speed")
        window.contentView?.wantsLayer = true
        window.contentView?.addSubview(field)
        field.sizeToFit()
        if shownFirst { window.displayIfNeeded() }
        field.shimmer(true, glint: true)
        window.displayIfNeeded()
        let copy = try #require(field.glintCopy), depth = try #require(copy.layer?.zPosition)
        #expect(field.subviews.filter { $0 !== copy }.allSatisfy { ($0.layer?.zPosition ?? 0) < depth })
    }

    /// The pen writes over the working name as bright as it is drawn, and fades it to the light's rest itself: a picture
    /// with the light on it was faded twice, and the name went dark as the pen came. The light goes on under the picture.
    @Test func aNameWrittenOverIsPicturedWithoutItsLight() throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 300, height: 40), styleMask: [], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .darkAqua)
        let field = NSTextField(labelWithString: "Test suite and CI speed")
        field.textColor = .white
        window.contentView?.addSubview(field)
        field.sizeToFit()
        field.shimmer(true)
        let light = try #require(field.layer?.mask), old = try #require(InkPen.old(field))
        #expect(field.layer?.mask === light)
        let rep = try #require(old.picture.representations.first as? NSBitmapImageRep)
        let middle = rep.pixelsWide / 4..<rep.pixelsWide * 3 / 4   // no light stands there before it moves
        let alphas = middle.flatMap { x in
            (0..<rep.pixelsHigh).map { rep.colorAt(x: x, y: $0)?.alphaComponent ?? 0 }
        }
        #expect(try #require(alphas.max()) > 0.9)
    }

    /// A blue name stands still under Reduce Motion and while it is renamed.
    @Test(arguments: [NSAppearance.Name.darkAqua, .aqua], [(true, false), (false, true)])
    func aGlintStandsAside(_ look: NSAppearance.Name, _ why: (reduced: Bool, renamed: Bool)) {
        Motion.pinned = why.reduced
        defer { Motion.pinned = nil }
        let field = NSTextField(labelWithString: "Test suite and CI speed")
        field.appearance = NSAppearance(named: look)
        field.sizeToFit()
        field.isEditable = why.renamed
        field.shimmer(true, glint: true)
        #expect(field.glintCopy == nil && field.layer?.mask == nil)
    }

    /// When the name is cut shorter (a narrower sidebar), the light fits the words that show.
    @Test func theLightFollowsTheNameWhenItIsCutShorter() throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let (field, lights) = try #require(lit("Sidebar status column for every chat"))
        field.setFrameSize(NSSize(width: 90, height: 16))
        field.refitShimmer()
        let span = words(field)
        #expect(abs(lights.bounds.width - 2 * (span.upperBound - span.lowerBound)) < 0.01)
    }

    /// A working tab is lit as its sidebar name is, whether it's the chosen tab or one behind it; an idle tab behind
    /// is in ink, as its name is.
    @Test(arguments: [(AgentStatus.working, true), (.working, false), (.idle, false)])
    func aWorkingTabIsLitChosenOrNot(_ row: (AgentStatus, Bool)) throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 300, height: 40), styleMask: [], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .darkAqua)
        let tab = TabButton()
        window.contentView?.addSubview(tab)
        tab.set(
            TabStrip.Item(id: "a", title: "One", toolTip: nil, badge: TabBadge(status: row.0)), selected: row.1,
            groupFocused: true)
        let words = tab.title
        let full = words.lit(.labelColor)
        if row.0 == .working {
            #expect(words.textColor == full && words.layer?.mask != nil)
        } else {
            #expect(words.textColor == .labelColor)
        }
    }

    /// A working tab's name and its light follow the theme at once: white on the dark one, the name stayed white on the
    /// light one, and was gone until its agent's next news.
    @Test func aWorkingTabFollowsTheTheme() {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 300, height: 40), styleMask: [], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .darkAqua)
        let tab = TabButton()
        window.contentView?.addSubview(tab)
        tab.set(
            TabStrip.Item(id: "a", title: "One", toolTip: nil, badge: TabBadge(status: .working)), selected: true,
            groupFocused: true)
        for dark in [true, false, true] {
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            #expect(drawnInk(tab.title)?.redComponent == (dark ? 1 : 0))
            #expect((tab.title.layer?.mask?.backgroundColor != nil) == dark)   // on a light ground nothing dims it
        }
    }

    /// The light on words SwiftUI draws crosses them without SwiftUI, which lays out the whole page of a chat for each
    /// frame it moves something in. It goes on once the words were out of the window, on a tab behind another.
    @Test func theLightCrossesAPagesWordsWithoutLayingItOut() async throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let page = CountedPage(rootView: AnyView(Text("Working").workingLight())), window = shown(page)
        defer { window.orderOut(nil) }
        #expect(try await waitFor { page.layers.contains { $0 is CAGradientLayer } })
        let light = try #require(page.layers.lazy.compactMap { $0 as? CAGradientLayer }.first)
        /// Whether the light gets some way over the words.
        func crosses() async throws -> Bool {
            let from = try #require(light.presentation()).startPoint.x
            return try await waitFor { abs((light.presentation()?.startPoint.x ?? from) - from) > 0.3 }
        }
        #expect(light.frame.size == page.fittingSize && light.frame.width > 20)
        #expect(light.endPoint.x < 0 && light.endPoint.y == light.startPoint.y)   // a picture shows the words at rest
        #expect(page.hitTest(NSPoint(x: page.bounds.midX, y: page.bounds.midY)) === page)   // it takes no clicks
        let laid = page.laid
        #expect(try await crosses())
        #expect(page.laid <= laid + 1)

        window.contentView = NSView()
        CATransaction.flush()
        window.contentView = page
        #expect(try await crosses())
    }

    /// So does what an agent says fade in, a block at a time, and it shows whole at the end.
    @Test func aBlockFadesInWithoutLayingThePageOut() async throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let page = CountedPage(rootView: AnyView(Text("It is done.").modifier(FadesIn(over: .black))))
        let window = shown(page)
        defer { window.orderOut(nil) }
        #expect(try await waitFor { page.layers.contains { $0.animation(forKey: "opacity") != nil } })
        let cover = try #require(page.layers.first { $0.animation(forKey: "opacity") != nil }), laid = page.laid
        #expect(cover.bounds.size == page.fittingSize && cover.backgroundColor == NSColor.black.cgColor)
        #expect(page.hitTest(NSPoint(x: page.bounds.midX, y: page.bounds.midY)) === page)
        #expect(try #require(cover.presentation()).opacity > 0)
        #expect(try await waitFor { cover.presentation()?.opacity == 0 })
        #expect(page.laid <= laid + 1)
    }

    /// Once there, it is as bright as what never faded. The system's greys (a list's numbers, a rule) are added to what
    /// is under them, and under a mask, which could fade it in too, there is nothing.
    @Test(arguments: [(NSAppearance.Name.darkAqua, 0x1e1e22), (.aqua, 0xfafafc)])
    func aBlockThatFadedInKeepsItsGreys(_ look: NSAppearance.Name, _ ground: Int) throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let ground = NSColor(hex: ground)
        func grey(over: NSColor?) -> some View { Rectangle().fill(.secondary).modifier(FadesIn(over: over)) }
        let page = HStack(spacing: 0) {
            grey(over: nil)
            grey(over: ground)
        }
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 80, height: 20), styleMask: [], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: look)
        let root = NSVisualEffectView()   // as in Kelp's window
        root.material = .sidebar
        window.contentView = root
        root.pin(NSHostingView(rootView: page.background(Color(nsColor: ground))))
        root.layoutSubtreeIfNeeded()
        let picture = try #require(root.bitmapImageRepForCachingDisplay(in: root.bounds))
        root.cacheDisplay(in: root.bounds, to: picture)
        let greys = [1, 3].map { picture.colorAt(x: picture.pixelsWide * $0 / 4, y: picture.pixelsHigh / 2) }
        #expect(greys[0] != nil && greys[0] == greys[1])
    }

    /// So a chat isn't laid out while nothing new comes, though its agent works.
    @Test func aChatRestsWhileItsAgentWorks() async throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [Session(id: "a", worktreeId: "w", cwd: "/p", command: "omp", agent: "omp", status: .working)]
        model.show(.init(turns: [.init(id: "q", role: .user, text: "Look at it")], more: false, known: true))
        let chat = ChatView(model: model, watched: Watched(.conversation, in: app), field: ChatField.Handle())
        let page = CountedPage(rootView: AnyView(chat)), window = shown(page)
        defer { window.orderOut(nil) }
        page.sizingOptions = []
        window.setContentSize(NSSize(width: 500, height: 400))
        #expect(try await waitFor { page.layers.contains { $0 is CAGradientLayer } })
        var laid = 0, still = 0
        #expect(
            try await waitFor(5) {
                still = page.laid == laid ? still + 1 : 0
                laid = page.laid
                return still == 10
            })
    }

    /// A working tab's light and the line under its title are laid when the tab first shows, before the title has a
    /// width. Once the strip lays the title out, both fit the words: they used to stay a point wide (in a window
    /// behind, where nothing laid them again), and the name was gone.
    @Test func aWorkingTabsLightFitsTheTitleOnceItIsLaidOut() throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 400, height: 40), styleMask: [], backing: .buffered, defer: true)
        let tab = TabButton()
        tab.set(
            TabStrip.Item(id: "a", title: "Analytics improvements", toolTip: nil, badge: TabBadge(status: .working)),
            selected: true, groupFocused: false)
        window.contentView?.addSubview(tab)
        tab.frame = CGRect(x: 0, y: 0, width: 300, height: 32)
        window.contentView?.layoutSubtreeIfNeeded()
        let lights = try #require(tab.title.layer?.mask?.sublayers?.first as? CAGradientLayer)
        let span = words(tab.title)
        #expect(span.upperBound - span.lowerBound > 50)
        #expect(abs(lights.bounds.width - 2 * (span.upperBound - span.lowerBound)) < 0.01)
        #expect(tab.title.layer?.mask?.frame == tab.title.layer?.bounds)
        let under = try #require(tab.line.path?.boundingBoxOfPath)
        #expect(tab.line.look == .dotted && abs(under.width - (span.upperBound - span.lowerBound)) < 0.01)
    }
}

/// A page of SwiftUI's that counts how often it is laid out.
private final class CountedPage: NSHostingView<AnyView> {
    var laid = 0
    override func layout() {
        laid += 1
        super.layout()
    }
    /// All its layers, masks too.
    var layers: [CALayer] {
        func inside(_ layer: CALayer) -> [CALayer] {
            [layer] + ((layer.sublayers ?? []) + [layer.mask].compactMap(\.self)).flatMap(inside)
        }
        return layer.map(inside) ?? []
    }
}

@MainActor private func shown(_ page: CountedPage) -> NSWindow {
    let window = NSWindow(
        contentRect: .init(x: 0, y: 0, width: 200, height: 40), styleMask: [], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = page
    window.orderFrontRegardless()
    return window
}
