import AppKit
import Core
import CorePhone
import DesignKit
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import BuiltinFiles
@testable import EditorKit
@_spi(Window) @testable import KelpKit

/// A model with every built-in's settings, for Settings' screens drawn in a window.
@MainActor private func settingsModel() -> AppModel {
    _ = testHome
    _ = NSApplication.shared
    let m = AppModel(builtins: Builtins.tested)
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
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    host.layoutSubtreeIfNeeded()
}

@MainActor private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
    ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
}

/// How tall `spec`'s row is in a grouped form.
@MainActor private func rowHeight(_ spec: SettingSpec, _ m: AppModel) throws -> CGFloat {
    let form = laidOut(Form { SettingRow(spec: spec) }.formStyle(.grouped).environment(m))
    return try #require(views(NSScrollView.self, in: form).first?.documentView).frame.height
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
    let number = SettingSpec(key: "test.size", title: "Font size", type: .number, help: "In points.")
    #expect(try rowHeight(spec, m) <= rowHeight(number, m))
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

/// `view`'s picture, and its colour at a point of `view` (flipped, as a hosting view is).
@MainActor private func picture(_ view: NSView) throws -> (NSPoint) -> NSColor? {
    let shot = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: shot)
    let scale = CGFloat(shot.pixelsWide) / view.bounds.width
    return { shot.colorAt(x: Int($0.x * scale), y: Int($0.y * scale))?.usingColorSpace(.sRGB) }
}

@MainActor private func differ(_ a: NSColor?, _ b: NSColor?) -> Bool {
    guard let a, let b else { return true }
    return abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent)
        + abs(a.blueComponent - b.blueComponent) > 0.06
}

/// Settings › Agent Catalog's Provider Presets is a bordered pull-down, as Reset to Default… beside it is, with its
/// edge on the column of the titles above (Command, Arguments, Environment). A form's Menu drew borderless, its title
/// 12 pt in from theirs.
@MainActor @Test func providerPresetsLinesUpWithTheTitles() throws {
    let m = settingsModel()
    let claude = try #require(m.catalog.all.first { $0.id == Session.claudeAgent && !$0.providers.isEmpty })
    let page = laidOut(Form { AgentsSettings(app: m).launch(claude) }.formStyle(.grouped).environment(m))
    let presets = try #require(views(NSPopUpButton.self, in: page).first { $0.itemTitles.first == "Provider Presets" })
    let edge = try #require(presets.superview).convert(presets.alignmentRect(forFrame: presets.frame), to: page)
    let command = try #require(views(NSTextField.self, in: page).first { $0.isEditable })
    let row = command.convert(command.bounds, to: page)
    let color = try picture(page)
    // The bezel starts at its edge: just inside, it isn't the card behind it.
    #expect(differ(color(NSPoint(x: edge.minX + 3, y: edge.midY)), color(NSPoint(x: edge.minX - 3, y: edge.midY))))
    // The Command title's first ink, from inside the card's margin, is at the same x.
    let card = color(NSPoint(x: edge.minX - 3, y: row.midY))
    let ink = try #require(
        stride(from: edge.minX - 8, to: row.minX, by: 0.5).first { x in
            stride(from: row.minY, to: row.maxY, by: 0.5).contains { differ(color(NSPoint(x: x, y: $0)), card) }
        })
    #expect(abs(ink - edge.minX) <= 2, "title at \(ink), presets at \(edge.minX)")
}

/// Launch's Command and Arguments stay beside their names in a longer language, in the card's width in a window as
/// Settings opens: "Argumentos" and "Аргументы" left no room for a field as wide as other pages' and stood over theirs.
@MainActor @Test func launchsFieldsLeaveRoomForLongerNames() throws {
    let m = settingsModel()
    let claude = try #require(m.catalog.all.first { $0.id == Session.claudeAgent && !$0.providers.isEmpty })
    let page = laidOut(Form { AgentsSettings(app: m).launch(claude) }.formStyle(.grouped).environment(m), width: 390)
    let presets = try #require(views(NSPopUpButton.self, in: page).first { $0.itemTitles.first == "Provider Presets" })
    let left = presets.convert(presets.bounds, to: page).minX
    let fields = views(NSTextField.self, in: page).filter(\.isEditable).map { $0.convert($0.bounds, to: page) }
        .sorted { $0.minY < $1.minY }
    #expect(fields.count == 3)
    let name = ("Argumentos" as NSString).size(withAttributes: [.font: NSFont.ui(TextSize.body)]).width
    #expect(fields[0].minX == fields[1].minX && fields[0].width == fields[1].width, "\(fields)")
    #expect(fields[0].minX - left > name + Metrics.pageInset, "\(fields[0]) from \(left)")
}

/// A picture setting's two or three tiles beside its title sit in the last columns of the five-column grids above and
/// below it (Text size and Tab width under Color theme). At a fixed width of their own they landed about 20 pt off.
@MainActor @Test(arguments: [600, 900] as [CGFloat])
func tilesBesideATitleSitInTheGridsColumns(width: CGFloat) throws {
    let m = settingsModel()
    func grid(_ options: [String], beside: AnyView?) -> PictureGrid {
        PictureGrid(
            key: "test.look", name: "Look", options: options, selection: .constant(options[0]), label: { $0 },
            art: { AnyView(Probe(name: $0)) }, beside: beside)
    }
    let page = laidOut(
        VStack(spacing: 0) {
            grid(["a", "b", "c", "d", "e"], beside: nil)
            grid(["x", "y", "z"], beside: AnyView(Text(verbatim: "Text size")))
            grid(["v", "w"], beside: AnyView(Text(verbatim: "Tab height")))
        }
        .environment(m), width: width)
    let probes = views(ProbeView.self, in: page)
    func span(_ name: String) throws -> ClosedRange<CGFloat> {
        let probe = try #require(probes.first { $0.name == name })
        let frame = probe.convert(probe.bounds, to: page)
        return (frame.minX.rounded()...frame.maxX.rounded())
    }
    #expect(try ["x", "y", "z"].map(span) == ["c", "d", "e"].map(span))
    #expect(try ["v", "w"].map(span) == ["d", "e"].map(span))
}

/// A tile's picture as a view of its own, to find where the tile is.
private struct Probe: NSViewRepresentable {
    let name: String
    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.name = name
        return view
    }
    func updateNSView(_ view: ProbeView, context: Context) {}
}

private final class ProbeView: NSView {
    var name = ""
}

/// Types `text` at the end of `field`, as the keyboard would, a key at a time.
@MainActor private func type(_ text: String, into field: NSTextField) throws {
    #expect(field.window?.makeFirstResponder(field) == true)
    let editor = try #require(field.currentEditor() as? NSTextView)
    editor.moveToEndOfDocument(nil)
    for key in text { editor.insertText(String(key), replacementRange: editor.selectedRange()) }
}

/// Settings › Phone's address is saved once editing ends (↩ or leaving the field), as a text row of Settings is, not
/// on every key; and it is bordered as they are.
@MainActor @Test func thePhonesAddressIsSavedWhenEditingEnds() throws {
    let m = settingsModel()
    m.settings.set(SettingKeys.phoneVia, "address")
    defer { m.settings.set(SettingKeys.phoneVia, nil) }
    let host = laidOut(Form { PhoneSettings(app: m) }.formStyle(.grouped).environment(m))
    let field = try #require(views(NSTextField.self, in: host).filter(\.isEditable).first)
    #expect(field.isBezeled)
    try type("https://mac.test", into: field)
    settle(host)
    #expect(m.settings[SettingKeys.phoneAddress] == "")
    host.window?.makeFirstResponder(nil)
    settle(host)
    #expect(m.settings[SettingKeys.phoneAddress] == "https://mac.test")
}

/// Settings › Profiles' Name, Commit name and Commit email go to settings.json once editing ends, not on every key.
@MainActor @Test func aProfilesFieldIsSavedWhenEditingEnds() async throws {
    let rig = try await AppRig(files: [:])
    defer { rig.done() }
    var home = Profile.personal
    home.name = "Home"
    _ = try await rig.client.call(SettingsSet(key: SettingKeys.kelpProfiles.key, value: .array([.from(home)])))
    let host = laidOut(ProfilesSettings().environment(rig.app))
    let window = try #require(host.window)   // kept while the test awaits
    func fields() -> [NSTextField] {
        host.layoutSubtreeIfNeeded()
        return views(NSTextField.self, in: host).filter(\.isEditable)
    }
    try await waitFor { fields().first?.stringValue == "Home" }   // the profiles were read
    func saved() -> JSONValue? { rig.app.settings.value(SettingKeys.kelpProfiles.key) }
    for index in 0..<3 {
        let field = try #require(fields().dropFirst(index).first), before = saved()
        try type("x", into: field)
        settle(host)
        #expect(field.stringValue.hasSuffix("x") && saved() == before, "field \(index)")
        window.makeFirstResponder(nil)
        try await waitFor { saved() != before }
    }
}

/// The marks and the one button of Tailscale's setup in each state it can be in: the step to do now has the button, a
/// failure sits on its own step, and later steps are grey with nothing to press.
@MainActor
@Test(
    arguments: [
        (TailscaleSteps(), nil, false, "now later later later later", .download),
        (
            TailscaleSteps(installed: true), "Tailscale isn't connected.", false, "done now later later later",
            .openTailscale
        ),
        (
            TailscaleSteps(installed: true, signedIn: true, hold: .httpsOff, approve: "https://a"),
            "Serve is not enabled on your tailnet.", false, "done done now later later", .approve("https://a")
        ),
        (
            TailscaleSteps(installed: true, signedIn: true, hold: .httpsOff, phone: true), "off", false,
            "done done now done later", .approve(TailscaleSteps.certificates)
        ),
        (
            TailscaleSteps(installed: true, signedIn: true, hold: .httpsOff), "off", true,
            "done done checking later later", nil
        ),
        (
            TailscaleSteps(installed: true, signedIn: true, hold: .portTaken), "taken", false,
            "done done failed later later", .check
        ),
        (TailscaleSteps(installed: true, hold: .noAnswer), "silent", false, "done failed later later later", .check),
        (TailscaleSteps(installed: true, signedIn: true), "It broke.", false, "done done failed later later", .check),
        (TailscaleSteps(installed: true, signedIn: true, serving: true), nil, false, "done done done now now", .pair),
        (
            TailscaleSteps(installed: true, signedIn: true, serving: true, phone: true), nil, false,
            "done done done done now", .pair
        ),
        (nil, nil, false, "checking", nil),
        (nil, "Kelp can't serve the phone's page", false, "failed", .check)
    ] as [(TailscaleSteps?, String?, Bool, String, PhoneSetup.Action?)])
func thePhonesSetupSaysWhatToDoNow(
    found: TailscaleSteps?, error: String?, checking: Bool, marks: String, action: PhoneSetup.Action?
) {
    let steps = PhoneSetup(PhoneState(error: error, tailscale: found), checking: checking).steps
    #expect(steps.map { "\($0.mark)" }.joined(separator: " ") == marks)
    #expect(steps.compactMap(\.action) == (action.map { [$0] } ?? []))
}

/// The steps fold into one line once a phone is paired, and come back when Tailscale stops serving the page.
@MainActor @Test func thePhonesSetupFoldsOnceItWorks() {
    let phone = PairedPhone(id: "a", name: "iPhone, Safari", push: false)
    let served = TailscaleSteps(installed: true, signedIn: true, serving: true)
    #expect(PhoneSetup.isOver(PhoneState(tailscale: served, phones: [phone])))
    #expect(!PhoneSetup.isOver(PhoneState(tailscale: served)))
    #expect(!PhoneSetup.isOver(PhoneState(tailscale: TailscaleSteps(installed: true), phones: [phone])))
}

/// Settings › Phone keeps a pairing code once it lapses, to say it expired; one gone early was used, and goes.
@MainActor
@Test(
    arguments: [
        ("new", "old", -60, "new"),   // the daemon's code
        (nil, "old", -1, "old"),   // lapsed: kept
        (nil, "old", 300, nil),   // gone before its time: a phone paired with it
        (nil, nil, 0, nil)
    ] as [(String?, String?, Double, String?)])
func aLapsedPairingCodeStays(link: String?, shown: String?, lapses: Double, kept: String?) {
    let now = Date()
    let code = PhoneSettings.code(
        shown.map { .init(link: $0, until: now.addingTimeInterval(lapses)) }, link: link,
        until: now.addingTimeInterval(600), now: now)
    #expect(code?.link == kept)
}

/// Each paired phone's row says it is connected now or when it was last used, then its notifications.
@MainActor @Test func aPairedPhonesRowSaysWhenItWasUsed() {
    let weeks = Date().addingTimeInterval(-21 * 86_400)
    let ago = weeks.formatted(.relative(presentation: .named))
    let rows: [(PairedPhone, String)] = [
        (PairedPhone(id: "a", name: "A", push: true, connected: true, used: weeks), "Connected now · Notifications on"),
        (
            PairedPhone(id: "b", name: "B", push: false, connected: false, used: weeks),
            "Last used \(ago) · Notifications off"
        ),
        (PairedPhone(id: "c", name: "C", push: true), "Notifications on")   // from a Kelp that didn't say
    ]
    for (phone, line) in rows { #expect(PhoneSettings.line(phone) == line, "\(phone.name)") }
}

/// The Agents built-in takes the event that a phone paired (and shows its banner).
@MainActor @Test func aPairedPhoneIsTakenByTheAgentsBuiltin() {
    let m = settingsModel()
    let event = PhonePairedEvent(phone: PairedPhone(id: "a", name: "iPhone, Safari", push: false))
    #expect(m.extensions.all.events.contains { $0(event) })
}

/// Settings › Profiles' Git section has two fields, each the profile's own: what's typed in Commit name shows there
/// alone. Both had the profile's id, so the form showed Commit email in both rows, and a name typed there was lost.
@MainActor @Test func theCommitNameFieldIsItsOwn() throws {
    let m = settingsModel()
    let page = laidOut(Form { ProfilesSettings() }.formStyle(.grouped).environment(m))
    let git = views(NSTextField.self, in: page).filter { $0.isEditable && $0.placeholderString == "Git’s own" }
    try #require(git.count == 2)
    let window = try #require(page.window)
    window.makeFirstResponder(git[0])
    let editor = try #require(git[0].currentEditor())
    editor.insertText("Ada")
    editor.insertNewline(nil)   // ↩ hands the text on
    settle(page)
    let shown = views(NSTextField.self, in: page).filter { $0.isEditable && $0.placeholderString == "Git’s own" }
    #expect(shown.map(\.stringValue) == ["Ada", ""])
}

/// A changed setting's dot turns into Reset under the pointer without the row growing, so the rows under it stay. In a
/// form, with words beside it, the row grew about 5.5 pt.
@MainActor @Test func aChangedRowsResetTakesNoMoreHeightThanItsDot() {
    func height(_ reset: String?) -> CGFloat {
        let form = Form {
            Toggle(isOn: .constant(true)) {
                HStack(spacing: Metrics.gap) {
                    Text("Show agent icons")
                    SettingRow.changedMark(reset: reset) {}
                }
            }
        }.formStyle(.grouped)
        let host = NSHostingView(rootView: form.frame(width: 420))
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }
    #expect(height("Reset to Default") == height(nil))
}

/// A text field's border is as wide on every Settings page (`Metrics.settingField`) and ends on its row's edge, where a
/// switch ends: on Settings › Profiles it stood out past the edge, and the others were narrower.
@MainActor @Test func aTextFieldEndsOnItsRowsEdge() throws {
    let m = settingsModel()
    let prefix = SettingSpec(key: "test.prefix", title: "Branch prefix", type: .string, help: "Before a branch’s name.")
    let form = laidOut(
        Form {
            SettingRow(spec: prefix)
            SettingField("Name", text: .constant("Personal"))
            Color.red.frame(height: 10).background(Edge())
        }.formStyle(.grouped).environment(m))
    let edge = try #require(views(EdgeView.self, in: form).first)
    let row = edge.convert(edge.bounds, to: form)
    let fields = views(NSTextField.self, in: form).filter(\.isEditable).map { $0.convert($0.bounds, to: form) }
    #expect(fields.count == 2)
    for field in fields {
        #expect(abs(field.maxX - row.maxX) < 1 && abs(field.width - Metrics.settingField) < 1, "\(field) in \(row)")
    }
}
/// As wide as its row: where the row's edges are.
private final class EdgeView: NSView {}
private struct Edge: NSViewRepresentable {
    func makeNSView(context: Context) -> EdgeView { EdgeView() }
    func updateNSView(_ view: EdgeView, context: Context) {}
}
