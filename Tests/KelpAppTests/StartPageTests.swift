import AppKit
import Core
import DesignKit
import SwiftUI
import Testing

@testable import KelpKit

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
    #expect(page.subviews.filter { !page.arrangedSubviews.contains($0) }.count == ghosts)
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

/// The labels and lines of a card laid out at the start page's width, in the card's own coordinates.
@MainActor private func laidOut(_ card: StartCard) -> (labels: [NSRect], lines: [NSRect], rows: [NSRect]) {
    card.translatesAutoresizingMaskIntoConstraints = false
    card.widthAnchor.constraint(equalToConstant: 460).isActive = true
    card.layoutSubtreeIfNeeded()
    func all(_ view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap(all) }
    let views = all(card)
    func frames(_ pick: (NSView) -> Bool) -> [NSRect] {
        // A label's text, not its frame, which is wider.
        views.filter(pick).map { $0.superview!.convert($0.alignmentRect(forFrame: $0.frame), to: card) }
            .sorted { ($0.minY, $0.minX) > ($1.minY, $1.minX) }
    }
    return (
        frames { $0 is NSTextField && $0.superview?.superview is StartRow && !$0.isHidden },
        frames { ($0 as? NSBox)?.boxType == .separator }, frames { $0 is StartRow }
    )
}

/// A line between two rows of a card starts at the label of the row over it and ends at that row's trailing inset, and
/// a column with no row under its last one has no line there.
@MainActor @Test(arguments: [(1, 3), (2, 4), (2, 3)])
func aCardsLinesStartAtTheirRowsLabel(columns: Int, count: Int) {
    let rows = (0..<count).map { StartRow(image: nil, title: "Row \($0)", shortcut: "⌘\($0)") {} }
    let card = laidOut(StartCard(rows: rows, columns: columns))
    let under = card.rows.filter { row in card.rows.contains { $0.minX == row.minX && $0.maxY < row.minY } }
    #expect(card.lines.count == under.count && card.lines.count == count - columns)
    for (line, row) in zip(card.lines, under) {
        let label = card.labels.filter { $0.minY >= row.minY && $0.maxY <= row.maxY && $0.minX > row.minX }
            .min { $0.minX < $1.minX }
        #expect(line.minX == label?.minX)
        #expect(line.maxX == row.maxX - StartRow.inset)
    }
}

/// An agent's tile says where a click starts it only while the pointer is on it; the others stay blank, at one height.
@MainActor @Test func onlyTheTileUnderThePointerSaysWhereItStarts() {
    let tiles = ["Claude Code", "Codex"].map { name in
        let tile = AgentTile(image: nil, title: name, key: nil) {}
        tile.offerNewGroup()
        return tile
    }
    let row = NSStackView(views: tiles)
    let window = onScreen(row)
    defer { offScreen(window) }
    func caption(_ tile: AgentTile) -> String? {
        func texts(_ v: NSView) -> [String] {
            ((v as? NSTextField).map { [$0.stringValue] } ?? []) + v.subviews.flatMap(texts)
        }
        return texts(tile).last   // over the tile's bottom inset
    }
    let event = NSEvent.enterExitEvent(
        with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        eventNumber: 0, trackingNumber: 0, userData: nil)!
    #expect(tiles.map(caption) == [" ", " "])
    tiles[1].mouseEntered(with: event)
    #expect(tiles.map(caption) == [" ", "In this folder"])
    tiles[1].mouseExited(with: event)
    #expect(tiles.map(caption) == [" ", " "])
}

/// The default agent's tile is marked by its shortcut in the corner; its border is every tile's, because an accent
/// outline read as a second keyboard focus.
@MainActor @Test func theDefaultTileIsMarkedByItsKeyNotItsBorder() {
    let plain = AgentTile(image: nil, title: "Codex", key: nil) {}
    let marked = AgentTile(image: nil, title: "Claude Code", key: "⌥⌘T") {}
    let window = onScreen(NSStackView(views: [plain, marked]))
    defer { offScreen(window) }
    for tile in [plain, marked] { tile.updateLayer() }   // as a display does
    #expect(plain.layer?.borderWidth ?? 0 > 0)
    #expect(marked.layer?.borderWidth == plain.layer?.borderWidth)
    #expect(marked.layer?.borderColor == plain.layer?.borderColor)
    func texts(_ v: NSView) -> [String] {
        ((v as? NSTextField).map { [$0.stringValue] } ?? []) + v.subviews.flatMap(texts)
    }
    #expect(texts(marked).contains("⌥⌘T") && !texts(plain).contains("⌥⌘T"))
}

/// A resting tile's icon and name stand in its middle: the caption comes over the bottom inset under the pointer and
/// keeps no blank line of its own.
@MainActor @Test(arguments: [false, true]) func aRestingTileCentresItsIconAndName(plan: Bool) throws {
    let tile = AgentTile(image: NSImage(), title: "Codex", key: nil) {}
    tile.offerNewGroup()
    tile.roomForPlan = plan
    let window = onScreen(tile)
    defer { offScreen(window) }
    tile.frame.size = NSSize(width: 120, height: tile.fittingSize.height + 20)   // a row's taller neighbour stretches it
    tile.layoutSubtreeIfNeeded()
    let column = try #require(tile.subviews.compactMap { $0 as? NSStackView }.first)
    let block = column.arrangedSubviews.filter { !$0.isHidden }.map { tile.convert($0.frame, from: column) }
        .reduce(NSRect.null) { $0.union($1) }
    #expect(abs(block.midY - tile.bounds.midY) <= 1)
}

/// The caption on the tile under the pointer, and with ⌘ held, in one case.
@MainActor @Test(arguments: [(false, false, " "), (true, false, "In this folder"), (true, true, "In a new group")])
func aTilesCaptionSaysWhereAClickStarts(hovering: Bool, newGroup: Bool, says: String) {
    #expect(AgentTile.place(hovering: hovering, newGroup: newGroup) == says)
}

/// Every group's heading on the start page has the one gap over it.
@MainActor @Test func everyHeadingOnTheStartPageHasOneGapOverIt() throws {
    _ = testHome
    let app = AppModel(builtins: [])
    let place = Worktree(id: "w", repoId: "r", branch: "main", path: NSTemporaryDirectory())
    let view = StartView(app: app, worktree: place)
    view.frame = NSRect(x: 0, y: 0, width: 800, height: 1600)
    view.layoutSubtreeIfNeeded()
    func all(_ v: NSView) -> [NSView] { v.subviews + v.subviews.flatMap(all) }
    let heads = all(view).compactMap { $0 as? NSTextField }.filter { ["Agents", "Open"].contains($0.stringValue) }
    #expect(heads.count == 2)
    for head in heads {
        let page = try #require(head.superview as? NSStackView)
        let index = try #require(page.arrangedSubviews.firstIndex(of: head))
        let over = try #require(page.arrangedSubviews[..<index].last { !$0.isHidden })
        let gap = page.isFlipped ? head.frame.minY - over.frame.maxY : over.frame.minY - head.frame.maxY
        #expect(gap == Metrics.blockGap, "\(head.stringValue)")
    }
}
