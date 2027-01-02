import AgentData
import AppKit
import Core
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// ⌘P's lines of what was said in any chat.
@MainActor
struct SaidRowsTests {
    /// Writes a Claude Code chat in the project's folder, long enough that its start isn't on the page at once.
    private func write(_ id: String, _ rig: AppRig, _ first: String) throws {
        let folder = ClaudeHistory.folder(cwd: rig.repo, root: rig.root.appendingPathComponent("projects"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let long = String(repeating: "The shed is by the river. ", count: 60)
        let lines = try ([first] + (1...80).map { "\($0). \(long)" }).enumerated().map { at, words in
            let isUsers = at % 2 == 0, role = isUsers ? "user" : "assistant"
            let entry: [String: Any] = [
                "type": role, "uuid": "\(id)-\(at)", "sessionId": id, "cwd": rig.repo,
                "timestamp": "2026-12-01T10:\(10 + at / 60):\(10 + at % 50).000Z",
                "message": ["role": role, "content": isUsers ? words as Any : [["type": "text", "text": words]] as Any]
            ]
            return String(decoding: try JSONSerialization.data(withJSONObject: entry), as: UTF8.self)
        }
        try (lines.joined(separator: "\n") + "\n").write(
            to: folder.appendingPathComponent(id + ".jsonl"), atomically: true, encoding: .utf8)
    }

    /// A chat with no row is found by its words, opens on them, and its agent stays unstarted.
    @Test func aClosedChatOpensAtItsWords() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let id = UUID().uuidString.lowercased()
        try write(id, rig, "Where did the lantern go?\nI had it at noon.")
        rig.app.extensions.reload()
        let main = MainWindowController(app: rig.app)
        defer { main.close() }
        let open = rig.app.quickOpen
        defer { open.panel.floatAway() }
        func rows() -> [QuickOpen.Item] {
            open.rows.compactMap { if case .item(let it) = $0, it.line != nil { it } else { nil } }
        }
        open.show(commandsOnly: false, text: "the LANTERN")
        #expect(try await waitFor(10) { !rows().isEmpty })
        let row = try #require(rows().first)
        #expect(open.rows.contains { if case .heading("In Chats") = $0 { true } else { false } })
        #expect(row.title.hasPrefix("Where did the lantern go?") && row.line == "You: Where did the lantern go?")

        let cell = QuickLineCell()
        cell.frame = NSRect(x: 0, y: 0, width: 640, height: 40)
        cell.show(row, try #require(row.line), typed: "the LANTERN")
        cell.layoutSubtreeIfNeeded()
        #expect(cell.note.convert(cell.note.bounds, to: cell).maxX > 620)   // the day is at the row's end

        row.action()
        let tab = { rig.app.workbench.focusedContent as? SessionTab }
        #expect(try await waitFor(10) { tab()?.pane.chat?.model.found.spot != nil })
        let shown = try #require(tab()), model = try #require(shown.pane.chat?.model)
        #expect(model.found.needle == "the LANTERN" && model.found.spots.count == 1)
        #expect(model.turns.contains { $0.id == model.found.spot?.turn })
        // It is only read: neither showing it nor a new connection starts its agent.
        shown.pane.settle(shown: true)
        #expect(!shown.pane.attached)
        let chat = try await rig.client.call(SessionList()).first { $0.id == shown.sessionId }
        #expect(chat?.status == .paused && chat?.pid == 0 && chat?.worktreeId == rig.workspace.id)
    }

    /// A list still being read shows what there is, and then the whole of it with the same row chosen.
    @Test func whatIsReadLaterJoinsTheRows() async throws {
        _ = testHome
        _ = NSApplication.shared
        let asked = Asked()
        let late = Builtin("test.late", "Late", "", icon: "doc") { _ in
            Contributions(quickSections: [
                QuickSection("Late", isMore: { asked.count < 3 }) { _ in
                    asked.count += 1
                    return (1...asked.count).reversed().map { n in QuickItem("Row \(n)", detail: "", line: "x") {} }
                }
            ])
        }
        let app = AppModel(builtins: [late])
        app.extensions.reload()
        let open = app.quickOpen
        defer { open.panel.floatAway() }
        open.show(commandsOnly: false, text: "row")
        let titles = { open.rows.compactMap { if case .item(let it) = $0 { it.title } else { nil } } }
        #expect(try await waitFor(10) { titles() == ["Row 3", "Row 2", "Row 1"] })
        #expect(asked.count == 3 && open.table.selectedRow == 3)   // Row 1, the first there was
    }
    @MainActor private final class Asked { var count = 0 }

    @Test func aDayIsSaidShortly() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        func day(_ month: Int, _ day: Int, year: Int = 2026, hour: Int = 12) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)))
        }
        let now = try day(12, 31)
        func said(_ date: Date) -> String { SaidRows.day(date, now: now, calendar: calendar) }
        #expect(try said(day(12, 31, hour: 9)) == day(12, 31, hour: 9).formatted(date: .omitted, time: .shortened))
        #expect(try said(day(12, 30, hour: 1)) == String(localized: "Yesterday"))
        #expect(try !said(day(12, 21)).contains("2026") && said(day(12, 21)).contains("21"))
        #expect(try said(day(12, 21, year: 2025)).contains("2025"))
    }
}
