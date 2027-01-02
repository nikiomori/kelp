import AppKit
import Core
import CoreDatabases
import DesignKit
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit

/// A change's rows as the trial run left them: `total` rows of orders, `before` the first ones.
private func refund(total: Int) -> QueryResult {
    var rows = QueryResult(
        id: "r", columns: ["id", "status"], rows: [["13", "refunded"], ["29", "refunded"], ["89", "refunded"]],
        total: total, changed: total, ms: 0)
    rows.change = RowChange(
        kind: .update, table: "orders", key: ["id"], before: [["13", "pending"], ["29", "pending"], ["89", "pending"]])
    return rows
}

/// The card asks in its title, says that nothing has changed yet, and Show names every row when the preview shows
/// only some.
@MainActor
@Test(arguments: [
    (
        refund(total: 43) as QueryResult?, nil as Int?, "Allow the agent to change 43 rows of orders?",
        "shop · tried first and rolled back: nothing has changed yet", "Show All 43 Rows"
    ),
    (
        refund(total: 3), nil, "Allow the agent to change 3 rows of orders?",
        "shop · tried first and rolled back: nothing has changed yet", "Show Rows"
    ),
    (
        nil, 12, "Allow the agent to change 12 rows in shop?",
        "shop · it couldn’t be tried first: nothing has changed yet", "Show Rows"
    ),
    (
        nil, nil, "Allow the agent to change shop?",
        "shop · it couldn’t be tried first: nothing has changed yet", "Show Rows"
    )
])
func theAskCardAsks(rows: QueryResult?, changed: Int?, title: String, place: String, show: String) {
    let card = DatabaseAskCard(app: AppModel(), worktree: "w")
    let run = DatabaseRun(
        id: "r", database: "shop", sql: "UPDATE orders SET status = 'refunded'", session: nil, at: Date(),
        state: .asks, changed: changed)
    card.say(run, rows)
    #expect(card.title.stringValue == title)
    #expect(card.place.stringValue == place)
    #expect(card.showButton.title == show)
}

/// A card asked about more rows while it stands gives the longer link its place anew, though it stays as tall.
@MainActor @Test func theAskCardArrangesItsNextLinkToo() {
    let pane = NSView(), card = DatabaseAskCard(app: AppModel(), worktree: "w")
    pane.pin(card)   // as tall as its pane, whatever it asks
    let window = halves(pane, 260)
    for (total, beside) in [(3, true), (43_000, false), (3, true)] {
        card.say(
            DatabaseRun(id: "r", database: "shop", sql: "DELETE", session: nil, at: Date(), state: .asks),
            refund(total: total))
        card.isHidden = false
        window.layoutIfNeeded()
        #expect((card.showButton.superview === card.buttons) == beside, "\(total)")
    }
}

/// The whole statement is shown in the editor's SQL colours: a keyword isn't the colour of a plain name.
@MainActor @Test func theAskCardColoursItsStatement() {
    let card = DatabaseAskCard(app: AppModel(), worktree: "w")
    let sql = "UPDATE orders SET status = 'refunded' WHERE status = 'pending'"
    card.say(DatabaseRun(id: "r", database: "shop", sql: sql, session: nil, at: Date(), state: .asks), nil)
    let text = card.sql.attributedStringValue
    #expect(text.string == sql && card.sql.toolTip == sql)
    func color(at index: Int) -> NSColor? {
        text.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
    }
    #expect(color(at: 0) != color(at: 7))   // UPDATE, orders
}
