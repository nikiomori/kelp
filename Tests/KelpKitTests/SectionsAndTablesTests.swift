import AppKit
import DesignKit
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit

// A list's section headings and a page's tables of data: each built one way.

/// A table of data `rows` long.
@MainActor private final class Rows: NSObject, NSTableViewDataSource {
    let count: Int
    init(_ count: Int) { self.count = count }
    func numberOfRows(in tableView: NSTableView) -> Int { count }
}

/// A table of data is striped only while it has rows: stripes with nothing on them read as a list still to come.
@MainActor @Test(arguments: [(rows: 0, striped: false), (rows: 3, striped: true)])
func aDataTableIsStripedOnlyWithRows(rows: Int, striped: Bool) {
    let table = NSTableView(), source = Rows(rows)
    table.addTableColumn(NSTableColumn(identifier: .init("a")))
    table.dataTable()
    table.dataSource = source
    table.reloadRows()
    #expect(table.usesAlternatingRowBackgroundColors == striped)
    #expect(table.style == .inset && table.rowSizeStyle == .custom)
}

/// Usage's stripe is a light grey over the page, never darker than it, and only every other row has one.
@MainActor @Test(arguments: [(true, 0.05), (false, 0)] as [(Bool, CGFloat)])
func aQuietRowsStripeIsALightGrey(striped: Bool, alpha: CGFloat) throws {
    let row = QuietRow(striped: striped)
    row.appearance = NSAppearance(named: .darkAqua)
    row.frame = NSRect(x: 0, y: 0, width: 200, height: 24)
    let rep = try #require(row.bitmapImageRepForCachingDisplay(in: row.bounds))
    row.cacheDisplay(in: row.bounds, to: rep)
    let ground = try #require(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB))
    #expect(abs(ground.alphaComponent - alpha) < 0.02 && (!striped || ground.redComponent > 0.9), "\(ground)")
}

/// A table whose first column takes the room the others leave keeps its last column in sight: opened in a narrower
/// view than its widths were kept in, in a wider one, and after someone widens another column.
@MainActor
@Test(arguments: [(kept: 1075, wide: 900), (kept: 1075, wide: 1400), (kept: 200, wide: 900)] as [(CGFloat, CGFloat)])
func aTablesLastColumnStaysInSight(kept: CGFloat, wide: CGFloat) {
    let name = "test-\(UUID().uuidString)"
    func table(width: CGFloat) -> (NSTableView, NSScrollView) {
        let scroll = NSScrollView(), table = NSTableView()
        scroll.documentView = table
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        for (id, width) in [("name", 300), ("part", 140), ("size", 72)] as [(String, CGFloat)] {
            let column = NSTableColumn(identifier: .init(id))
            column.width = width
            column.minWidth = 48
            table.addTableColumn(column)
        }
        table.dataTable(autosave: name)
        scroll.frame = NSRect(x: 0, y: 0, width: width, height: 200)
        scroll.layoutSubtreeIfNeeded()
        return (table, scroll)
    }
    defer {
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasSuffix(name) {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
    func fits(_ table: NSTableView, _ scroll: NSScrollView) -> Bool {
        let end = table.rect(ofColumn: 2).maxX, room = scroll.contentView.bounds.width
        return end <= room && end > room - 40   // the inset style's own margin
    }
    let (before, old) = table(width: 2000)
    before.tableColumns[0].width = kept   // what a window of another width left
    withExtendedLifetime(old) {}
    let (now, scroll) = table(width: wide)
    #expect(fits(now, scroll), "\(now.tableColumns.map(\.width))")
    #expect(now.tableColumns[1].width == 140)
    now.tableColumns[1].width = 220
    #expect(fits(now, scroll) && now.tableColumns[1].width == 220, "\(now.tableColumns.map(\.width))")
    scroll.frame.size.width = wide - 200
    scroll.layoutSubtreeIfNeeded()
    #expect(fits(now, scroll), "\(now.tableColumns.map(\.width))")
}

/// A heading asked to turn its chevron while it isn't on screen yet (a list's row just made) turns it once it is
/// there with a size, rather than not at all.
@MainActor @Test func aHeadingTurnsItsChevronOnceItIsShown() throws {
    let heading = SectionHeading("Changes", count: 2, open: true)
    let chevron = try #require(heading.chevron)
    heading.turn()
    #expect(chevron.layer?.animation(forKey: "turn") == nil)
    let window = onScreen(heading)
    defer { offScreen(window) }
    heading.frame = NSRect(x: 0, y: 0, width: 200, height: Metrics.rowSection)
    heading.layoutSubtreeIfNeeded()
    #expect(chevron.layer?.animation(forKey: "turn") != nil)
}

/// A heading the list hands to another section shows that section, and a fold's turn asked for the old one is gone.
@MainActor @Test func aReusedHeadingShowsItsNewSection() throws {
    let heading = SectionHeading("Changes", count: 2, open: true)
    heading.turn()
    heading.show("Staged", count: nil, open: false)
    let window = onScreen(heading)
    defer { offScreen(window) }
    heading.frame = NSRect(x: 0, y: 0, width: 200, height: Metrics.rowSection)
    heading.layoutSubtreeIfNeeded()
    #expect(heading.chevron?.layer?.animation(forKey: "turn") == nil)
    #expect(heading.accessibilityLabel() == "Staged" && heading.accessibilityHelp() == "Expand")
    let words = all(heading).compactMap { ($0 as? NSTextField)?.stringValue }
    #expect(words.contains("Staged") && !words.contains("Changes"))
    let capsules = all(heading).compactMap { $0 as? CountCapsule }
    #expect(capsules.allSatisfy { $0.isHidden })
}

@MainActor private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
