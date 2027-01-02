import AppKit
import Core
import DesignKit
import SwiftUI
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit

/// A part of the start page that hides (Templates once the last is deleted, the plan warning, Run) leaves its picture
/// fading where it stood while the parts after it slide up; one that stays leaves none, and under Reduce Motion
/// nothing fades.
@MainActor @Test(arguments: [(true, false, 1), (false, false, 0), (true, true, 0)])
func aPartThatHidesLeavesItsPicture(hides: Bool, reduced: Bool, ghosts: Int) {
    let page = NSStackView(views: [NSTextField(labelWithString: "Templates"), NSTextField(labelWithString: "Run")])
    page.orientation = .vertical
    page.detachesHiddenViews = true
    let window = onScreen(page, reduced: reduced)
    defer { offScreen(window) }
    page.layoutSubtreeIfNeeded()
    let part = page.arrangedSubviews[0]
    part.settleInPage { part.hideInPage(hides) }
    #expect(part.isHidden == hides)
    #expect(page.ghosts.count == ghosts)
}

/// A sheet's field names sit in a column of one width, whatever the longest is, so the fields don't move when Repeat's
/// Hourly brings "At minute".
@MainActor @Test func aSheetsFieldsStayPutWhenALongerNameComes() {
    func width(_ name: String) -> CGFloat {
        let form = Form { Text("09:00").formField(Text(name)) }.formStyle(.columns)
        return NSHostingView(rootView: form).fittingSize.width
    }
    #expect(width("At") == width("At minute"))
}

private func pointer(_ type: NSEvent.EventType) -> NSEvent {
    NSEvent.enterExitEvent(
        with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0,
        trackingNumber: 0, userData: nil)!
}

@MainActor private func labels(_ view: NSView) -> [NSTextField] {
    view.subviews.flatMap { ($0 as? NSTextField).map { [$0] } ?? labels($0) }.filter { !$0.isHidden }
}

/// A name on the start page is grey and comes up to full ink under the pointer, with no plate behind it. The one Return
/// starts is in full ink always.
@MainActor @Test(arguments: [false, true]) func aNameTakesFullInkUnderThePointer(isDefault: Bool) throws {
    let row = StartRow(image: nil, title: "Codex", isDefault: isDefault) {}
    let window = onScreen(row)
    defer { offScreen(window) }
    let name = try #require(labels(row).first)
    let rest: NSColor = isDefault ? .labelColor : .secondaryLabelColor
    #expect(name.textColor == rest)
    row.mouseEntered(with: pointer(.mouseEntered))
    #expect(name.textColor == .labelColor && row.layer?.backgroundColor == nil)
    row.mouseExited(with: pointer(.mouseExited))
    #expect(name.textColor == rest)
}

/// How full an agent's plan is stands after its name in the plan's colour, with the reset in the tooltip, and goes
/// when there is none to say. VoiceOver hears both.
@MainActor @Test func aPlansShareStandsAfterTheName() throws {
    let row = StartRow(image: nil, title: "Grok") {}
    row.offerNewGroup()
    let window = onScreen(row)
    defer { offScreen(window) }
    row.show((0.76, "76%", "76% · 3:40pm", "Resets 3:40pm", .textOrange))
    #expect(labels(row).map(\.stringValue) == ["Grok", "76%"] && labels(row)[1].textColor == .textOrange)
    #expect(row.toolTip?.hasSuffix("Resets 3:40pm") == true && row.accessibilityLabel() == "Grok, 76% · 3:40pm")
    row.show(nil)
    #expect(labels(row).map(\.stringValue) == ["Grok"] && row.accessibilityLabel() == "Grok")
    #expect(row.toolTip?.contains("⌘-click") == true)   // what a click does stays said
}

/// The empty screen of a group in a project, `width` wide, with what `statistics` gives for its foot.
@MainActor private func startPage(
    width: CGFloat, path: String = NSTemporaryDirectory(),
    statistics: (@MainActor (Worktree) async -> NSView?)? = nil
) -> StartView {
    _ = testHome
    let counts = Builtin("test.counts", "Counts", "", icon: "doc") { _ in Contributions(statistics: statistics) }
    let app = AppModel(builtins: [counts])
    app.extensions.reload()
    let view = StartView(app: app, worktree: Worktree(id: "w", repoId: "r", branch: "main", path: path))
    view.frame = NSRect(x: 0, y: 0, width: width, height: 1600)
    view.layoutSubtreeIfNeeded()
    return view
}

/// Agents and Open stand side by side on the page's one left edge, the headings a gap over their rows, and one under
/// the other in a pane too narrow for both.
@MainActor @Test(arguments: [(800, true), (400, false)] as [(CGFloat, Bool)])
func theTwoListsStandSideBySideWhereTheyFit(width: CGFloat, beside: Bool) throws {
    let view = startPage(width: width)
    let heads = ["Agents", "Open"].map { title in labels(view).first { $0.stringValue == title } }
    let agents = try #require(heads[0]), open = try #require(heads[1])
    let groups = try [agents, open].map { try #require($0.superview as? StartGroup) }
    let frames = groups.map { $0.convert($0.bounds, to: nil) }
    #expect(beside == (frames[0].minX < frames[1].minX) && beside == (abs(frames[0].maxY - frames[1].maxY) < 0.5))
    #expect(abs(frames[0].width - frames[1].width) < 0.5)
    #expect(frames[0].minX >= 24 && frames[1].maxX <= width - 24)
    for group in groups {
        let first = group.arrangedSubviews[1].frame
        let gap = group.isFlipped ? first.minY - group.head.frame.maxY : group.head.frame.minY - first.maxY
        #expect(gap == Metrics.gap, "\(group.head.stringValue)")
        let row = try #require(group.arrangedSubviews.last as? StartRow)
        #expect(row.frame.minX == 0 && row.frame.width == group.bounds.width)
    }
}

/// What went on in the project comes in at the page's foot, and no row moves for it. With nothing to count there is no
/// block, and a project on a server, whose agents keep their logs there, isn't asked about.
@MainActor @Test(arguments: [(true, false, 1), (false, false, 1), (true, true, 0)])
func theStatisticsComeInAtTheFoot(counted: Bool, remote: Bool, asks: Int) async throws {
    _ = testHome
    let folder = Paths.root.appendingPathComponent("remote/box/app-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    if remote {
        try JSONEncoder().encode(RemoteHost(host: "box", path: "/srv/app"))
            .write(to: folder.appendingPathComponent(RemoteHost.marker))
    }
    let block = NSTextField(labelWithString: "142 chats")
    var asked = 0
    let view = startPage(width: 800, path: folder.path) { _ in
        asked += 1
        return counted ? block : nil
    }
    let open = try #require(labels(view).first { $0.stringValue == "Open" })
    let before = open.convert(open.bounds, to: nil)
    await mainActorTurns()
    view.layoutSubtreeIfNeeded()
    #expect(asked == asks)
    #expect((block.superview != nil && !block.isHidden) == (counted && !remote))
    #expect(open.convert(open.bounds, to: nil) == before)
    if let page = block.superview as? NSStackView { #expect(page.arrangedSubviews.last === block) }
}

/// Usage stands last in what the page and the "+" menu offer, after every other extension's entry, with its key.
@MainActor @Test func usageIsTheLastThingToOpen() throws {
    let bare = BareApp()
    bare.app.extensions.reload()
    let choices = NewTabChoices.open(bare.app, bare.workspace) {}
    #expect(choices.count { $0.title == "Usage" } == 1 && choices.count > 4)
    let last = try #require(choices.last)
    #expect(last.title == "Usage" && last.key.map(KeyBindings.display) == "⌥⌘U")
}

/// What Kelp itself offers to open is drawn by Kelp, on one grid and at one size, so no icon in the column stands
/// bigger or heavier than the next. An SF Symbol among them has a size of its own.
@MainActor @Test func everythingToOpenHasAnIconOfOneSize() throws {
    let bare = BareApp()
    bare.app.extensions.reload()
    // On a host tmux is offered whether or not this Mac has it.
    let folder = Paths.root.appendingPathComponent("remote/box/icons-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try JSONEncoder().encode(RemoteHost(host: "box", path: "/srv/app"))
        .write(to: folder.appendingPathComponent(RemoteHost.marker))
    let host = Worktree(repoId: bare.project.id, branch: "main", path: folder.path)
    let choices = [bare.workspace, host].flatMap { NewTabChoices.open(bare.app, $0) {} }
    #expect(choices.contains { $0.title == "tmux Session…" })
    for choice in choices {
        let row = try #require(StartRow(choice).subviews.first as? NSStackView)
        let icon = try #require((row.arrangedSubviews.first as? NSImageView)?.image)
        #expect(icon.size == NSSize(width: 18, height: 18), "\(choice.title): \(choice.symbol)")
    }
}
