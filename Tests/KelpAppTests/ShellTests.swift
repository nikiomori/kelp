import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinActivity
@testable import BuiltinAgents
@testable import BuiltinBrowser
@testable import BuiltinFiles
@testable import BuiltinGit
@testable import BuiltinIssues
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// A project's icon is looked for off the main thread: its initial shows at once, the icon once it's found.
@MainActor @Test func aProjectsIconIsFoundOffTheMainThread() async throws {
    let dir = testHome + "/icon-\(UUID().uuidString.prefix(6))"
    try FileManager.default.createDirectory(atPath: dir + "/public", withIntermediateDirectories: true)
    let svg =
        #"<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><circle cx="16" cy="16" r="10" fill="red"/></svg>"#
    try svg.write(toFile: dir + "/public/favicon.svg", atomically: true, encoding: .utf8)
    let view = NSImageView(), app = AppModel(builtins: Builtins.tested)
    ProjectIcon.show(dir, in: view, app: app)
    let initial = try #require(view.image)
    #expect(try await waitFor { view.image !== initial })
    #expect(view.image !== initial && view.image?.size == NSSize(width: 32, height: 32))
    #expect(ProjectIcon.image(for: dir, app: app) === view.image)   // found once
}

/// Its window losing focus ends the rows' pointer events: a card left open would be laid out over and over, for hours.
@MainActor @Test func aHoverCardGoesWithItsWindowsFocus() async throws {
    let rig = try await AppRig()
    defer { rig.done() }
    let vc = NSViewController()
    vc.view = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
    rig.show(vc, 200, 200)
    let card = HoverCard(app: rig.app)
    card.open(.project(rig.project.id), rect: NSRect(x: 0, y: 0, width: 200, height: 24), in: vc.view)
    #expect(card.shownKind != nil)
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: NSWindow())   // another window's: not its
    await mainActorTurns()
    #expect(card.shownKind != nil)
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: vc.view.window)
    #expect(try await waitFor { card.shownKind == nil })
}

/// A tab's look is compared with its last on every session's change: a new image each time never equals it.
@MainActor @Test func anAgentsIconIsTheSameImageUntilItsSourceChanges() {
    let app = AppModel(builtins: Builtins.tested)
    let id = "some-agent-without-an-icon"
    let letter = app.catalog.icon(id)
    #expect(letter != nil && letter === app.catalog.icon(id))
    #expect(letter !== app.catalog.icon(id, size: 24))
    #expect(app.catalog.icon("shell") === app.catalog.icon(nil))
    for key in app.agentIcons.made.keys { app.agentIcons.made[key]?.source = NSImage() }   // not what agentIcons holds now
    #expect(app.catalog.icon(id) !== letter)
    let tile = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { r in
        NSColor.red.setFill()
        r.fill()
        return true
    }
    #expect(app.agentIcons.grey(tile) === app.agentIcons.grey(tile))
}

/// Off stays off: a tab's refresh must not start a fade on a glow nobody sees.
@MainActor @Test func aGlowAskedForWhatItAlreadyShowsDoesNothing() {
    let glow = EdgeGlow(radius: 4, spread: 2)
    glow.show(nil, breathing: false)
    #expect(glow.isHidden)
    glow.show(.systemOrange, breathing: false)
    #expect(!glow.isHidden)
    glow.alphaValue = 0.3
    glow.show(.systemOrange, breathing: false)
    #expect(glow.alphaValue == 0.3)
}

@Test func agesAreAsShortAsARowAllows() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    func ago(_ s: Double) -> String { shortAgo(now.addingTimeInterval(-s), now: now) }
    #expect(ago(5) == "now" && ago(59) == "now")
    #expect(ago(60) == "1m" && ago(3599) == "59m")
    #expect(ago(3600) == "1h" && ago(82799) == "23h" && ago(86399) == "1d")   // the one part shown is rounded
    #expect(ago(86400 * 3) == "3d")
    #expect(shortAgo(now.addingTimeInterval(60), now: now) == "now")   // a clock a little ahead never shows a negative age
    #expect(shortAgo(nil) == "")
}

@MainActor @Test func everyBuiltinThemeIsCompleteAndUnique() {
    let themes = ThemeManager.builtin + Theme.looks + Theme.popular
    #expect(Set(themes.map(\.id)).count == themes.count)
    for t in themes {
        guard let term = t.terminal, let palette = term.palette else {
            Issue.record("\(t.id): no terminal colors")
            continue
        }
        #expect(palette.count == 16, "\(t.id): the terminal needs all 16 ANSI colors")
        #expect(["dark", "light"].contains(t.appearance), "\(t.id)")
        let colors = [term.background, term.foreground, term.cursor, term.selection].compactMap { $0 } + palette
        #expect(
            colors.allSatisfy { $0.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil },
            "\(t.id): a color isn't #rrggbb")
    }
}

/// How bright a colour is, and two colours' contrast, as WCAG counts them.
private func luminance(_ hex: String) -> Double {
    guard let c = NSColor(hex: hex)?.usingColorSpace(.sRGB) else { return -1 }
    let f = { (v: CGFloat) in v <= 0.03928 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
    return 0.2126 * f(c.redComponent) + 0.7152 * f(c.greenComponent) + 0.0722 * f(c.blueComponent)
}
private func contrast(_ a: String, _ b: String) -> Double {
    let l = [luminance(a), luminance(b)].sorted()
    return (l[1] + 0.05) / (l[0] + 0.05)
}

/// A look is only as good as what can be read on it: what it names must exist, its text must stand out from its card.
@Test func everyLookNamesWhatExistsAndStaysReadable() {
    for t in Theme.looks {
        guard let term = t.terminal, let code = t.editor, let w = t.window else {
            Issue.record("\(t.id): a look sets all three")
            continue
        }
        #expect(contrast(term.foreground, term.background) >= 7, "\(t.id): text")
        // Ghostty holds colours against the background times its opacity: on a light see-through terminal they'd go black.
        if t.appearance == "light", let opacity = term.opacity {
            let held = (term.palette ?? []).filter {
                (opacity * luminance(term.background) + 0.05) / (luminance($0) + 0.05) < 2.9
            }
            #expect(held.isEmpty, "\(t.id): \(held) go black")
        }
        #expect(contrast(code.comment ?? "", term.background) >= 2.5, "\(t.id): comments")
        if let accent = w.accent { #expect(contrast(accent, w.surface ?? "") >= 3, "\(t.id): accent") }
        #expect(w.ambient.map { WindowLook.Ambient.Kind(rawValue: $0) != nil } ?? true, "\(t.id): ambient")
        #expect(w.font.map { ["mono", "serif", "rounded"].contains($0) } ?? true, "\(t.id): font")
        #expect(
            [w.surface, w.card, w.border, w.accent].compactMap { $0 }.allSatisfy {
                $0 == "material" || NSColor(hex: $0) != nil
            }, "\(t.id): a color")
    }
}

/// The other built-in themes are other people's palettes, kept as published, so they are held to less than a look is:
/// text that passes for body text (4.5:1) and comments that can be told from the page.
@MainActor @Test func everyBuiltInThemeStaysReadable() {
    for t in ThemeManager.builtin + Theme.popular {
        guard let term = t.terminal else { continue }   // it follows the system or Ghostty: no palette of its own
        let text = contrast(term.foreground, term.background)
        #expect(text >= 4.5, "\(t.id): text \(text)")
        if let comment = t.editor?.comment {
            let quiet = contrast(comment, t.editor?.background ?? term.background)
            #expect(quiet >= 2, "\(t.id): comments \(quiet)")
        }
    }
}

@MainActor @Test func aThemeBuildsItsWindow() throws {
    let nord = try #require(Theme.popular.first { $0.id == "nord" }), kelp = try #require(ThemeManager.builtin.first)
    #expect(ThemeManager.windowLook(nil, terminalOpacity: 1, forced: nil) == WindowLook())   // Ghostty's: the system's window
    #expect(ThemeManager.windowLook(nil, terminalOpacity: 0.6, forced: 0.6).card == .clear)
    // Kelp's own: solid sheets on macOS's glass, which only a surface of a theme's own would cover.
    let sheets = ThemeManager.windowLook(kelp, terminalOpacity: 1, forced: nil)
    #expect(sheets.card == NSColor(hex: "#ffffff") && sheets.surface == nil && !sheets.solid && !sheets.seeThrough)
    let own = ThemeManager.windowLook(nord, terminalOpacity: 1, forced: nil)
    #expect(own.card == NSColor(hex: "#2e3440") && own.solid && !own.seeThrough)
    // Settings › Terminal opacity opens up any theme: the card goes clear, the desktop comes through the surface.
    let open = ThemeManager.windowLook(nord, terminalOpacity: 0.6, forced: 0.6)
    #expect(open.card == .clear && open.seeThrough && !open.solid && open.surface?.alphaComponent == 0.6)
    // A see-through look keeps its own surface when nothing forces it.
    let blueprint = try #require(Theme.looks.first { $0.id == "kelp.blueprint" })
    let look = ThemeManager.windowLook(blueprint, terminalOpacity: 0.5, forced: nil)
    #expect(look.card == .clear && look.solid && look.ambient?.kind == .grid)
    // Halftone's card keeps its colour under see-through editors: the dots are drawn on it, not the desktop.
    let halftone = try #require(Theme.looks.first { $0.id == "kelp.halftone" })
    let dots = ThemeManager.windowLook(halftone, terminalOpacity: 0.12, forced: nil)
    #expect(dots.seeThrough && dots.card == NSColor(hex: "#121119") && dots.ambient?.kind == .halftone)
}

/// The desktop in dots: a dot a cell, as big as the cell is light, in the cell's own colour; none where it is black.
@Test func halftoneDotsFollowThePicturesLight() throws {
    #expect(Halftone.dot(lightness: 0) == 0)
    #expect(Halftone.dot(lightness: 0.25) < Halftone.dot(lightness: 1))
    // A picture white on its left half, black on its right.
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("halftone-\(UUID()).png")
    defer { try? FileManager.default.removeItem(at: url) }
    let half = NSImage(size: NSSize(width: 120, height: 60), flipped: false) { rect in
        NSColor.white.setFill()
        rect.fill()
        NSColor.black.setFill()
        NSRect(x: 60, y: 0, width: 60, height: 60).fill()
        return true
    }
    let bytes = half.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))
    try #require(bytes?.representation(using: .png, properties: [:])).write(to: url)
    let picture = try #require(Halftone.picture(url, size: NSSize(width: 120, height: 60), scale: 1))
    let bitmap = NSBitmapImageRep(cgImage: picture)
    let cell = Int(Halftone.cell), middle = cell / 2
    #expect((bitmap.colorAt(x: middle, y: middle)?.brightnessComponent ?? 0) > 0.5)   // a dot's centre, left
    #expect((bitmap.colorAt(x: 90 + middle, y: middle)?.alphaComponent ?? 1) == 0)   // nothing, right
}

/// A theme Kelp no longer has, still in someone's settings.json, shows the one that took its place, not Ghostty's.
@MainActor @Test func aRemovedThemeShowsItsReplacement() {
    let app = AppModel(builtins: Builtins.tested)
    for (old, new) in [("kelp.neon", "kelp.dark"), ("kelp.aurora", "kelp.dark"), ("kelp.paper", "kelp.paper")] {
        app.settings.apply([SettingKeys.theme.key: .string(old)])
        #expect(app.themes.shown?.id == new, "\(old)")
    }
}

/// Match System shows the theme picked for each mode, Kelp's own when none is picked or the picked one is gone. Each
/// mode's pop-up lists no theme made for the other mode.
@MainActor
@Test(
    arguments: [
        ([:], false, "kelp.light"), ([:], true, "kelp.dark"),
        ([SettingKeys.lightTheme.key: "github-light"], false, "github-light"),
        ([SettingKeys.lightTheme.key: "github-light"], true, "kelp.dark"),
        ([SettingKeys.darkTheme.key: "nord"], true, "nord"),
        ([SettingKeys.darkTheme.key: "kelp.neon"], true, "kelp.dark"),
        ([SettingKeys.darkTheme.key: "gone"], true, "kelp.dark")
    ] as [([String: String], Bool, String)])
func matchSystemShowsTheThemePickedForEachMode(picked: [String: String], dark: Bool, shows: String) {
    let app = AppModel(builtins: Builtins.tested)
    app.settings.apply(picked.mapValues(JSONValue.string))
    #expect(app.themes.matched(dark: dark) == shows)
    #expect(app.themes.fitting(dark: dark).allSatisfy { $0.appearance != (dark ? "light" : "dark") })
    #expect(app.themes.fitting(dark: dark).contains { $0.id == shows })
}

@Test func coloursTakeAlpha() throws {
    #expect(try #require(NSColor(hex: "#ffffff80")).alphaComponent == CGFloat(0x80) / 255)
    #expect(try #require(NSColor(hex: "#102030")).alphaComponent == 1)
    #expect(NSColor(hex: "#fff") == nil && NSColor(hex: "#ffffff8") == nil)
}

/// Restart from the sidebar: the new agent takes its old tab in its own workspace, which isn't the one on screen.
@MainActor @Test func aRestartedAgentKeepsItsTabInItsOwnWorkspace() {
    let app = AppModel(builtins: Builtins.tested), host = EditorHost(app: app)
    var l = WorkspaceLayout()
    let old = l.add("session:old")
    l.add("file:///x")
    l.save("other", to: app.uiState)
    host.replaceInBackground("session:old", with: "session:new", workspace: "other")
    app.workbench.layouts.save()
    let after = WorkspaceLayout.load("other", from: app.uiState)
    #expect(after.tab(uri: "session:new")?.id == old.id && after.tab(uri: "session:old") == nil)
    #expect(after.allTabs.count == 2)
}

/// The shell follows what a tab shows through observed state, not a callback the tab calls: an untitled file that
/// gets text shows its dot.
@MainActor @Test func aTabsLookIsObserved() async throws {
    let tab = UntitledTab(uri: "untitled:1", app: AppModel(builtins: Builtins.tested))
    var looks: [TabLook] = []
    track(owner: tab, now: false) {
        TabLook(tab)
    } changed: {
        looks.append($0)
    }
    tab.editor.setText("x")
    tab.editor.onChange?("x")   // as typing does
    #expect(try await waitFor { !looks.isEmpty })
    #expect(looks.map(\.isEdited) == [true])
}

/// What a follower reads goes with the follower's owner, though none of it changed since.
@MainActor @Test func whatIsFollowedGoesWithTheFollowersOwner() {
    weak var read: AppModel?
    var seen = 0
    autoreleasepool {
        let app = AppModel(builtins: []), owner = NSObject()
        read = app
        track(owner: owner) {
            app.sessions.count
        } changed: { _ in
            seen += 1
        }
    }
    #expect(seen == 1 && read == nil)
}

/// Values tracked as one are the same only while each of them is.
@Test func valuesTrackedAsOneDifferWhenAnyDoes() {
    #expect(Values(1, "a", [true]) == Values(1, "a", [true]))
    #expect(Values(1, "a", [true]) != Values(1, "a", [false]))
    #expect(Values(1, "a", [true]) != Values(2, "a", [true]))
}

/// A dropped tab's hint covers its pane's share of the area, from the edge it goes to.
@Test func aDropHintIsItsPanesShareFromTheEdge() {
    let area = NSRect(x: 0, y: 0, width: 90, height: 60)
    #expect(area.share(1 / 3, from: .maxX) == NSRect(x: 60, y: 0, width: 30, height: 60))
    #expect(area.share(1 / 2, from: .minY) == NSRect(x: 0, y: 0, width: 90, height: 30))
    #expect(area.share(1 / 2, from: .maxY) == NSRect(x: 0, y: 30, width: 90, height: 30))
}

/// Past the newest four, editor areas go; one with unsaved files stays listed, and goes on a later switch once saved.
@MainActor @Test func anAreaKeptForUnsavedFilesGoesOnceSaved() {
    var unsaved: Set<String> = ["e"]
    var (recent, gone) = EditorHost.evicting(["a", "b", "c", "d", "e", "f"], keep: 4) { unsaved.contains($0) }
    #expect(recent == ["a", "b", "c", "d", "e"] && gone == ["f"])
    unsaved = []
    (recent, gone) = EditorHost.evicting(["g"] + recent, keep: 4) { unsaved.contains($0) }
    #expect(recent == ["g", "a", "b", "c"] && gone == ["d", "e"])
}

/// A group's own window first opens on the largest display the main window isn't on; with one display, beside the main
/// window rather than exactly over it, and never past the display's edges.
@MainActor @Test func aGroupsOwnWindowOpensOnAnotherDisplay() {
    let laptop = NSRect(x: 0, y: 0, width: 1512, height: 944), studio = NSRect(x: 1512, y: 0, width: 2560, height: 1415)
    let other = OwnWindow.frame(NSSize(width: 1100, height: 760), screens: [laptop, studio], avoiding: laptop)
    #expect(studio.contains(other) && other.midX == studio.midX)
    let alone = OwnWindow.frame(NSSize(width: 1100, height: 760), screens: [laptop], avoiding: laptop)
    #expect(laptop.contains(alone) && alone.midX != laptop.midX)
    let big = OwnWindow.frame(NSSize(width: 3000, height: 2000), screens: [laptop], avoiding: laptop)
    #expect(laptop.contains(big))
}

/// Agents Side by Side is in the title bar only with two agents or more that would tile: not a terminal, a run, an ended
/// or paused one, nor another workspace's.
@MainActor @Test func sideBySideCountsTheAgentsThatWouldTile() {
    _ = testHome
    let m = AppModel(builtins: Builtins.tested)
    func s(_ w: String, _ agent: String, _ status: AgentStatus = .working) -> Session {
        Session(worktreeId: w, cwd: "/", command: agent, agent: agent, status: status, title: agent)
    }
    m.sessions = [
        s("w1", "claude"), s("w1", "shell"), s("w1", "custom"), s("w1", "codex", .exited), s("w1", "codex", .paused),
        s("w2", "codex")
    ]
    #expect(WindowBar.liveAgents(m, in: "w1") == 1)
    m.sessions.append(s("w1", "codex", .idle))
    #expect(WindowBar.liveAgents(m, in: "w1") == 2)
}

/// A form sheet's fields end where its buttons end, and its names stand in one column.
@MainActor @Test func aFormSheetsFieldsEndWhereItsButtonsEnd() {
    let field = NSTextField(), cancel = NSButton(title: "Cancel", target: nil, action: nil)
    let buttons = NSStackView(views: [NSView(), cancel])
    let grid = SheetForm.grid([("URL", field)])
    let stack = SheetForm.stack([grid, buttons], wide: [buttons], width: Metrics.sheetWidth)
    stack.frame = NSRect(x: 0, y: 0, width: Metrics.sheetWidth, height: 200)
    stack.layoutSubtreeIfNeeded()
    let fieldEnd = field.convert(field.bounds, to: stack).maxX,
        buttonsEnd = buttons.convert(buttons.bounds, to: stack).maxX
    #expect(fieldEnd == buttonsEnd && buttonsEnd == Metrics.sheetWidth - Metrics.sheetInset)
    #expect(grid.column(at: 0).width == Metrics.formLabel)
}

/// What a template runs again for a tab: an agent anew, a Run command with its title, a shell for a plain terminal;
/// each read back into the session it starts in the new group.
@MainActor @Test func aTemplateRunsAgainWhatRanInATab() {
    func session(_ agent: String, _ argv: [String], title: String = "") -> Session {
        var s = Session(
            worktreeId: "w", cwd: "/", command: argv.first ?? "", agent: agent, status: .working, title: title)
        s.argv = argv
        return s
    }
    let dev = LayoutTemplates.run(
        LayoutTemplates.running(session("custom", ["/bin/zsh", "-lc", "npm run dev"], title: "dev")))
    #expect(dev.command == "npm run dev" && dev.title == "dev" && dev.agent == nil)
    let claude = LayoutTemplates.run(LayoutTemplates.running(session("claude", ["claude"])))
    #expect(claude.agent == "claude" && claude.command == nil)
    let shell = LayoutTemplates.run(LayoutTemplates.running(session("shell", ["/bin/zsh", "-l"])))
    #expect(shell.agent == "shell" && shell.command == nil)
}

/// A terminal is always there to start: a default set to it holds before Kelp has checked which agents are installed
/// (on a new Mac that list is empty, and New Agent fell back to an agent that may not be there at all).
@MainActor @Test func aTerminalDefaultHoldsBeforeAgentsAreChecked() {
    let app = AppModel(builtins: Builtins.tested)
    app.settings.apply([SettingKeys.defaultAgent.key: .string(Session.shellAgent)])
    #expect(app.catalog.defaultAgent == Session.shellAgent)
}

/// New Agent starts the agent the setting names while it is installed (a terminal always is), and else the first agent
/// installed: whichever agents this Mac has.
@MainActor @Test func theDefaultAgentIsTheSettingsWhileInstalled() {
    let app = AppModel(builtins: Builtins.tested)
    for id in app.catalog.all.map(\.id) + [Session.shellAgent, "not-an-agent"] {
        app.settings.apply([SettingKeys.defaultAgent.key: .string(id)])
        let installed = app.catalog.installed.map(\.id)
        let expected =
            id == Session.shellAgent || installed.contains(id)
            ? id : installed.first ?? SettingKeys.defaultAgent.fallback
        #expect(app.catalog.defaultAgent == expected, "\(id)")
    }
}

/// A banner raised in a window with a toolbar and no editor area (Settings) starts under the toolbar's band, not inside
/// it; a window with only a title bar keeps it under the title bar.
@MainActor @Test(arguments: [true, false]) func aBannerStartsUnderTheWindowsToolbar(toolbar: Bool) {
    _ = NSApplication.shared
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
        styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: true)
    if toolbar {
        window.toolbar = NSToolbar(identifier: "test")
        window.toolbarStyle = .unified
    }
    let band = (window.contentView?.frame.height ?? 0) - window.contentLayoutRect.height
    #expect(Banner.top(in: window) >= band)
    #expect(toolbar ? band > WindowBar.height : Banner.top(in: window) == WindowBar.height)
}
