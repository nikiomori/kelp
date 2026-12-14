import AppKit
import Core
import Testing

@testable import BuiltinAgents
@testable import BuiltinDatabases
@testable import KelpKit

private func db(
    _ name: String, _ engine: DatabaseInfo.Engine = .postgres, host: String? = nil, database: String? = nil,
    path: String? = nil, ssh: String? = nil
) -> DatabaseInfo {
    var db = DatabaseInfo(name: name, engine: engine)
    db.host = host
    db.database = database
    db.path = path
    db.ssh = ssh
    return db
}

/// Kelp's name for an unnamed one ("AGR_GIS@pg-prod-ro") shows without its host, which the line under it says; a name
/// with an "@" of its own stays whole.
@MainActor @Test func aDatabasesShownNameLeavesOutTheHostItsNameEndsWith() {
    #expect(DatabasePanelRows.shownName(db("AGR_GIS@pg-prod-ro", host: "pg-prod-ro.internal")) == "AGR_GIS")
    #expect(DatabasePanelRows.shownName(db("me@work", host: "db.example.com")) == "me@work")
    #expect(DatabasePanelRows.shownName(db("@pg", host: "pg")) == "@pg")   // nothing before the "@"
    #expect(DatabasePanelRows.shownName(db("AGR_GIS@pg-prod-ro")) == "AGR_GIS@pg-prod-ro")   // no host to check
}

/// Where a database is: a file by its name, a server by host and database (not the database again when it's the name
/// shown), and the ssh host it's reached through.
@MainActor @Test func aDatabasesPlaceIsItsFileOrItsHostAndDatabase() {
    #expect(DatabasePanelRows.place(db("shop", .sqlite, path: "/p/data/shop.sqlite3")) == "shop.sqlite3")
    #expect(DatabasePanelRows.place(db("app", host: "db.example.com", database: "app_dev")) == "db.example.com/app_dev")
    #expect(DatabasePanelRows.place(db("webdb", host: "box", database: "WebDB")) == "box")
    #expect(DatabasePanelRows.place(db("app", host: "localhost", database: "app", ssh: "jump")) == "localhost via jump")
    #expect(DatabasePanelRows.place(db("bare")) == "")   // nothing known: an empty line
}

/// A run's line: how many rows it read or changed and when, else the word for what stopped it, in its colour.
@MainActor @Test func aRunSaysWhatItDidOrWhatStoppedIt() {
    func run(_ state: DatabaseRun.State, rows: Int? = nil, changed: Int? = nil) -> DatabaseRun {
        DatabaseRun(
            id: "r", database: "d", sql: "", session: nil, at: Date(), state: state, rows: rows, changed: changed)
    }
    #expect(DatabasePanelRows.outcome(run(.done, rows: 200)).hasPrefix("200 · "))
    #expect(DatabasePanelRows.outcome(run(.done, rows: 5, changed: 3)).hasPrefix("3 changed · "))   // a change says so
    #expect(
        DatabaseRun.State.allCases.filter { $0 != .done }.map { DatabasePanelRows.outcome(run($0)) }.sorted()
            == ["asks", "denied", "failed", "refused"])
    #expect(DatabasePanelRows.color(.asks) == .textOrange)
    #expect(DatabasePanelRows.color(.refused) == .textRed && DatabasePanelRows.color(.failed) == .textRed)
    #expect(
        DatabasePanelRows.color(.done) == .secondaryLabelColor
            && DatabasePanelRows.color(.denied) == .secondaryLabelColor)
}

/// The environment a list shows: Production is only ever the user's word; else what they said; else Local for a file
/// or this Mac's server; a server elsewhere nobody tagged shows none.
@MainActor @Test func aDatabasesShownEnvironmentIsTheUsersWordOrWhereItIs() {
    var tagged = db("app", host: "db.example.com")
    tagged.production = true
    tagged.environment = .staging
    #expect(DatabaseLook.shownStage(tagged) == .production)
    tagged.production = false
    #expect(DatabaseLook.shownStage(tagged) == .staging)
    #expect(DatabaseLook.shownStage(db("shop", .sqlite, path: "/p/shop.sqlite3")) == .local)
    #expect(DatabaseLook.shownStage(db("app", host: "localhost")) == .local)
    #expect(DatabaseLook.shownStage(db("app", host: "db.example.com")) == nil)
    #expect(DatabaseLook.shownStage(db("app", host: "localhost", ssh: "box")) == nil)   // localhost of another machine
}

/// The form's word under the environment: what it means for agents, and a warning when one elsewhere is called Local
/// or Development.
@MainActor @Test func theFormWarnsWhenADatabaseElsewhereIsntCalledProduction() {
    let warning = "Not on this Mac: pick Production if it is one."
    #expect(DatabaseForm.why(.local, elsewhere: true) == warning)
    #expect(DatabaseForm.why(.development, elsewhere: true) == warning)
    #expect(DatabaseForm.why(.staging, elsewhere: true) == DatabaseLook.meaning(.staging))
    #expect(DatabaseForm.why(.local, elsewhere: false) == DatabaseLook.meaning(.local))
}

/// The grid's row height follows the density setting; anything unknown is compact.
@MainActor @Test func theGridsRowsAreAsTallAsTheDensitySays() {
    #expect(ResultGrid.height("comfortable") > ResultGrid.height("normal"))
    #expect(ResultGrid.height("normal") > ResultGrid.height("compact"))
    #expect(ResultGrid.height("whatever") == ResultGrid.height("compact"))
}

/// JSON keeps numbers as numbers but not a code with a leading zero, a cell's JSON as JSON, and text that only starts
/// like JSON as text. A column's type decides: a text column's digits stay text, a number column's long integer keeps
/// every digit, and what JSON has no number for (NaN, Infinity, 1e999) is text rather than a crash.
@MainActor @Test func rowsCopyAsJSONKeepTheirTypes() {
    let json = ResultText.json(["zip", "n", "f", "bad"], [["02134", "0", "1.5", "{not json"]])
    #expect(json.contains(#""zip" : "02134""#) && json.contains(#""n" : 0"#) && json.contains(#""f" : 1.5"#))
    #expect(json.contains(#""bad" : "{not json""#))
    let columns = ["id", "phone", "word", "f", "huge"]
    let typed = ResultText.json(
        columns, [["1234567890123456789", "5551234", "inf", "NaN", "1e999"], ["2", "5550000", "x", "-Infinity", "1"]],
        types: ["bigint", "text", "text", "double precision", nil])
    #expect(typed.contains(#""id" : 1234567890123456789"#) && typed.contains(#""phone" : "5551234""#))
    #expect(
        typed.contains(#""word" : "inf""#) && typed.contains(#""f" : "NaN""#) && typed.contains(#""f" : "-Infinity""#))
    #expect(typed.contains(#""huge" : "1e999""#) && typed.contains(#""huge" : 1"#))
    #expect(ResultText.tsv(["a", "b"], [["1", nil]]) == "a\tb\n1\tNULL")
}

/// A column of numbers costs about what a column of words does to copy as JSON: each value was checked against a regex
/// parsed again for it, twice, which made a few thousand rows take seconds.
@MainActor @Test func manyNumbersCopyAsJSONWithoutParsingTheirPatternEach() {
    let numbers = (0..<5_000).map { ["\($0).5"] }, words = (0..<5_000).map { ["word \($0)"] }
    let clock = ContinuousClock()
    // The best of five each, in turns: a busy machine stops one for longer than it takes.
    var counted = Duration.seconds(60), worded = counted
    for _ in 0..<5 {
        counted = min(counted, clock.measure { _ = ResultText.json(["n"], numbers) })
        worded = min(worded, clock.measure { _ = ResultText.json(["w"], words) })
    }
    #expect(counted < worded * 10, "\(counted) against \(worded)")
}

/// The panel's rows in order: a copy under the database it's of, a stopped one's problem, a chat that changes it
/// without asking and the migrations it hasn't applied under it, All My Databases
/// by group (a folded group shows only its card), and what was found leaves out the rest.
@MainActor @Test func thePanelsRowsAreInTheirOrder() {
    var copy = db("shop_fix", host: "localhost", database: "shop_fix")
    copy.copy = BranchCopy(of: "shop", worktreeId: "w", at: Date())
    var dev = db("dev"), loose = db("loose")
    dev.group = "Work"
    var list = DatabasePanelList(
        databases: [copy, db("shop", host: "localhost", database: "shop")], library: [dev, loose],
        folded: ["Work"], health: ["shop": DatabaseHealth(name: "shop", state: .stopped)],
        migrations: ["shop": 2, "shop_fix": 0], allowed: ["shop": ["chat"]])
    func names(_ rows: [DatabasesPanel.Row]) -> [String] {
        rows.map {
            switch $0 {
            case .heading(let h): "heading \(h)"
            case .database(let db, let library): (library ? "lib " : "") + db.name
            case .problem(let db, _): "problem \(db.name)"
            case .migrations(let db, let count): "migrations \(db.name) \(count)"
            case .allowsAll(let db, let session): "allows \(db.name) \(session)"
            case .group(let name, let count): "group \(name) \(count)"
            case .project(let count): "project \(count)"
            case .use(let empty): "use \(empty)"
            case .asks(let run), .run(let run): "run \(run.id)"
            }
        }
    }
    #expect(
        names(list.rows) == [
            "project 2", "shop", "problem shop", "allows shop chat", "migrations shop 2", "shop_fix", "use false",
            "heading library(2)",
            "group Work 1",
            "lib loose"
        ])
    list.find = "dev"
    #expect(names(list.rows) == ["project 2", "use false", "heading library(2)", "group Work 1", "lib dev"])
}

/// The compare tab's grid: a row for each table that differs, in `kelp db diff`'s order, with the rows the copy has
/// more or fewer (or both's, when the same), then one line for the tables the same in both.
@MainActor @Test func theCompareTabsRowsFoldTheTablesTheSame() {
    let comparison = DatabaseComparison(
        copy: "shop_fix", original: "shop", branch: "fix",
        tables: [
            .init(name: "customers", change: .same, rows: 5, was: 5),
            .init(name: "order_items", change: .same, rows: 8, was: 20),
            .init(name: "orders", change: .changed, columns: ["+ paid_at TEXT"], rows: 1240, was: 1240),
            .init(name: "products", change: .same, rows: 3, was: 3),
            .init(name: "refunds", change: .added, rows: 37)
        ])
    #expect(
        DatabaseCompareTab.rows(comparison) == [
            ["orders", "+ paid_at TEXT", 1240.formatted()], ["refunds", "new table", "+37"],
            ["order_items", "same", "−12"], ["2 more", "same", "same"]
        ])
}

/// The ask card's risk line says each kind in its own words, with what goes counted when Kelp counted it.
@MainActor @Test func theAskCardSaysWhatMakesAChangeRisky() {
    let rows: [(ChangeRisk, String)] = [
        (ChangeRisk(kind: .noWhere, table: "orders"), "No WHERE: every row of orders changes."),
        (
            ChangeRisk(kind: .dropColumn, table: "orders", column: "note", values: 113),
            "Drops a column: 113 values of note go with it. Undo This Change can’t bring them back."
        ),
        (
            ChangeRisk(kind: .drop, table: "\"Order Items\"", values: 1),
            "Drops a table: 1 row of Order Items goes with it. Undo This Change can’t bring it back."
        ),
        (ChangeRisk(kind: .drop, table: "orders_idx"), "Drops orders_idx. Undo This Change can’t bring it back."),
        (
            ChangeRisk(kind: .truncate, table: "orders", values: 12),
            "Empties a table: 12 rows of orders go. Undo This Change can’t bring them back."
        ),
        (ChangeRisk(kind: .noUndo, table: "orders"), "Undo This Change can’t put these rows back.")
    ]
    for (risk, said) in rows { #expect(DatabaseAskCard.sentence(risk) == said) }
}

/// A batch's risk shows on the card too: the daemon reads one for several statements as for one.
@MainActor @Test func theAskCardSaysABatchsRisk() {
    let card = DatabaseAskCard(app: AppModel(), session: "s", worktree: "w")
    let run = DatabaseRun(
        id: "r", database: "shop", sql: "DELETE FROM orders; DELETE FROM items", session: "s",
        at: Date(), state: .asks)
    var rows = QueryResult(id: "r", columns: [], rows: [], total: 0, ms: 0)
    rows.statements = [
        StatementResult(sql: "DELETE FROM orders", changed: 3), StatementResult(sql: "DELETE FROM items", changed: 1)
    ]
    rows.risk = ChangeRisk(kind: .noWhere, table: "orders")
    card.say(run, rows)
    #expect(!card.riskLine.isHidden)
    #expect(card.risk.stringValue == "No WHERE: every row of orders changes.")
}
