import AppKit
import Core
import DesignKit
import Testing

@testable import BuiltinTasks
@testable import KelpKit

/// A task's card answers as every choice does: the hover grey under the pointer, and darker still while it's held.
@MainActor @Test func aBoardCardDarkensWhileHeld() throws {
    let app = AppModel(builtins: [])
    let list = TaskPage(
        path: "/tmp/kelp-board-press/.kelp/artifacts/tasks/doc.md", slug: "tasks", title: "Tasks",
        tasks: [TaskLine(id: "a", text: "Fix the inset", line: 4, section: "Inbox")], isList: true,
        sections: ["Inbox"])
    let board = TaskBoard(model: TasksModel(app: app))
    board.show([(.ideas, TaskViews.rows([("r", [list])], session: app.session))])
    func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    let card = try #require(all(board.scroll).first { $0 is TaskCell }?.superview)
    let enter = try #require(
        NSEvent.enterExitEvent(
            with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil))
    let down = try #require(
        NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1))
    card.mouseEntered(with: enter)
    let hover = card.layer?.backgroundColor
    card.mouseDown(with: down)
    #expect(card.layer?.backgroundColor != hover)
}
