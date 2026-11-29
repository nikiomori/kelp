import AppKit
import DesignKit
import Testing

@testable import KelpKit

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

/// The parked agents' heading shows their count on a section's capsule, and VoiceOver reads it as one line.
@MainActor @Test func theParkedHeadingCountsOnACapsule() throws {
    let heading = parkedHeader(count: 3)
    let capsule = try #require(all(heading).compactMap { $0 as? CountCapsule }.first)
    #expect(capsule.text == "3" && !capsule.isHidden)
    #expect(heading.accessibilityLabel() == "Parked, 3")
}

@MainActor private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
