import AppKit
import Testing

@testable import AppTestKit
@testable import DesignKit

/// A page's column of sources (`SourceList`): a heading can't be chosen, a row says how many its source holds,
/// choosing a row shows its source, and a reload keeps the chosen source's row chosen, or none once it is gone.
@MainActor @Test func aSourceListKeepsTheChosenSourceChosen() {
    var chosen = "b"
    let list = SourceList<String>(label: "Lists", chosen: { chosen }, choose: { chosen = $0 })
    _ = list.table.plainList("s")
    list.show([.heading("Heads"), .source("a"), .source("b")], counts: ["a": 2])
    #expect(list.table.selectedRow == 2)
    #expect(!list.tableView(list.table, shouldSelectRow: 0) && list.tableView(list.table, shouldSelectRow: 1))
    #expect(list.view(for: "a").accessibilityLabel() == "a, 2" && list.view(for: "b").accessibilityLabel() == "b")
    list.table.selectRowIndexes([1], byExtendingSelection: false)
    #expect(chosen == "a")
    list.show([.source("b")], counts: [:])
    #expect(list.table.selectedRow == -1)
}
