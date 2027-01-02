import AppKit
import Core
import CoreDatabases
import DesignKit
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import BuiltinDatabases
@_spi(Window) @testable import KelpKit

// What an agent's work with databases shows on its tab, its row, its card and in the Databases panel.

private let now = Date(timeIntervalSince1970: 1_000_000)

private func place(_ database: String = "app_dev", running: Int = 0, ago: TimeInterval = 0) -> AgentDatabases.Place {
    .init(worktreeId: "w", database: database, running: running, at: now.addingTimeInterval(-ago), reads: 1)
}

/// A statement takes a few milliseconds: its database stays lit for ten seconds after it, and all along while one runs.
@MainActor @Test func aDatabaseStaysLitForTenSeconds() {
    let rows: [(AgentDatabases.Place, Bool, TimeInterval?)] = [
        (place(ago: 0), true, 10), (place(ago: 7), true, 3), (place(ago: 10), false, nil),
        (place(running: 1, ago: 600), true, nil)
    ]
    for (place, lit, next) in rows {
        let (spots, dark) = AgentsAtDatabases.lit([AgentDatabases(session: "s", places: [place])], at: now)
        #expect(spots.isEmpty == !lit && dark == next, "\(place)")
    }
    let two = [AgentDatabases(session: "s", places: [place(ago: 2), place("logs", ago: 6)])]
    #expect(AgentsAtDatabases.lit(two, at: now).1 == 4)   // comes back for the first that goes dark
}

/// An app with one chat, whose agent is `status`, and what kelpd says of its databases.
@MainActor private func app(_ status: AgentStatus, _ agent: AgentDatabases) -> (AppModel, Session) {
    let app = AppModel()
    var chat = Session(worktreeId: "w", cwd: "/tmp", command: "claude", argv: ["claude"])
    chat.agent = "claude"
    chat.status = status
    var mine = agent
    mine.session = chat.id
    app.sessions = [chat]
    app.land(AgentDatabasesEvent(agents: [mine]))
    return (app, chat)
}

/// The mark: grey until the turn ends, then gone, and with a check for as long as Allow All holds.
@MainActor @Test func theMarkGoesWithTheTurnUnlessAllowAllHolds() throws {
    let worked = AgentDatabases(session: "", places: [place()]), allows = AgentDatabases(session: "", allowsAll: true)
    let rows: [(AgentStatus, AgentDatabases, Bool, Bool)] = [   // status, agent, a mark, its check
        (.working, worked, true, false), (.waiting, worked, true, false), (.done, worked, false, false),
        (.done, allows, true, true)
    ]
    for (status, agent, shown, checked) in rows {
        let (app, chat) = app(status, agent)
        let marks = DatabaseMarks.row(.agent(chat.id), app)
        #expect(marks.map(\.place) == (shown ? [.tab, .button] : []), "\(status)")
        #expect((marks.first?.checked ?? false) == checked)
        #expect(marks.allSatisfy { $0.glow == nil })   // the last statement was long ago
    }
}

/// The card's words for a step and for the counts.
@MainActor @Test func theCardSaysWhatTheAgentDid() {
    let steps: [(AgentDatabases.Step, String)] = [
        (.init(.reads, table: "orders", rows: 3, at: now), "reads orders"),
        (.init(.reads, at: now), "reads"),
        (.init(.changes, table: "orders", rows: 3, at: now), "changes 3 rows of orders"),
        (.init(.changes, table: "orders", rows: 1, at: now), "changes 1 row of orders"),
        (.init(.changes, rows: 4, at: now), "changes 4 rows"),
        (.init(.changes, at: now), "changes the database")
    ]
    for (step, words) in steps { #expect(AgentDatabaseCard.words(step) == words) }
    var some = place()
    (some.reads, some.changes) = (12, 1)
    #expect(AgentDatabaseCard.counts(some) == "12 reads · 1 change")
    (some.reads, some.changes) = (1, 0)
    #expect(AgentDatabaseCard.counts(some) == "1 read")
}

/// The question's card, in the chat and over a database's tab, offers Allow All, but not for a change that always asks.
@MainActor @Test func theAskCardOffersAllowAllUnlessItAlwaysAsks() {
    let card = DatabaseAskCard(app: AppModel(), worktree: "w")
    for always in [nil, true] as [Bool?] {
        let run = DatabaseRun(
            id: "r", database: "shop", sql: "DROP TABLE orders", session: "s", at: now, state: .asks,
            alwaysAsks: always)
        card.say(run, nil)
        #expect(card.allowAll.isHidden == (always == true))
    }
}

/// The question over a narrow tab drops Allow All, so Allow stays inside the tab; the tab's card is the chat's card.
@MainActor @Test(arguments: [(1100.0, true), (480, false)])
func aNarrowAskCardKeepsAllow(width: Double, offersAll: Bool) throws {
    let tab = DatabaseTab(uri: "db:w1/shop?run=r1", app: AppModel(builtins: []))
    let box = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 600))
    box.addSubview(tab.view)
    tab.view.translatesAutoresizingMaskIntoConstraints = false
    // As wide as its pane, which the editor's split lets a wider content push.
    let pane = tab.view.widthAnchor.constraint(equalToConstant: width)
    pane.priority = .defaultLow
    NSLayoutConstraint.activate([
        pane, tab.view.leadingAnchor.constraint(equalTo: box.leadingAnchor),
        tab.view.topAnchor.constraint(equalTo: box.topAnchor),
        tab.view.bottomAnchor.constraint(equalTo: box.bottomAnchor)
    ])
    let run = DatabaseRun(
        id: "r1", database: "shop", sql: "UPDATE orders SET status = 'refunded'", session: "s", at: now,
        state: .asks, changed: 3)
    tab.askCard.say(run, nil)
    tab.askCard.isHidden = false
    box.layoutSubtreeIfNeeded()
    #expect(tab.askCard.superview != nil && tab.askCard.isDescendant(of: tab.view))
    #expect(tab.askCard.buttons.detachedViews.contains(tab.askCard.allowAll) != offersAll)
    let allow = try #require(tab.askCard.buttons.arrangedSubviews.last)
    #expect(allow.convert(allow.bounds, to: box).maxX <= width)
}

/// The tab shows the mark after its title, a click on it opens what the agent ran, and the rest of the tab stays the
/// tab's own.
@MainActor @Test func aTabsMarkTakesItsOwnClick() throws {
    var opened = 0
    let tab = TabButton()
    var item = TabStrip.Item(id: "t", title: "Cart total is wrong", icon: nil, toolTip: nil)
    tab.set(item, selected: true, groupFocused: true)
    #expect(tab.workMark.isHidden)
    item.mark = RowMark(.tab, symbol: "cylinder.split.1x2", tint: .systemOrange, tip: "Works with app_dev") {
        opened += 1
    }
    #expect(tab.set(item, selected: true, groupFocused: true))   // wider: the strip measures again
    tab.frame = NSRect(x: 0, y: 0, width: 260, height: 28)
    tab.layoutSubtreeIfNeeded()
    let at = tab.workMark.convert(NSPoint(x: tab.workMark.bounds.midX, y: tab.workMark.bounds.midY), to: tab.superview)
    #expect(tab.hitTest(at) === tab.workMark)
    #expect(tab.hitTest(NSPoint(x: 60, y: 14)) === tab)
    tab.workMark.onClick?()
    #expect(opened == 1)
    #expect(tab.accessibilityLabel()?.contains("Works with app_dev") == true)
    let plain = try #require(tab.workMark.image?.size.width)
    item.mark = RowMark(.tab, symbol: "cylinder.split.1x2", tip: "Changes rows without asking", checked: true)
    #expect(tab.set(item, selected: true, groupFocused: true))
    #expect(try #require(tab.workMark.image?.size.width) > plain)   // the check stands beside it
}
