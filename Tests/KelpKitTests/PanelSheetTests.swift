import AppKit
import TestSupport
import Testing

@testable import AppTestKit
@testable import DesignKit

/// `runSheet(panel)`, as Add Project and every Save As call it, begins the panel as a panel. Put up as a plain sheet, a
/// panel is never started: it shows, but takes no click and never ends.
@MainActor
@Test func runSheetBeginsAPanelAsAPanel() async throws {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered,
        defer: true)
    window.orderFrontRegardless()   // a window never on screen gets no sheet
    defer { window.orderOut(nil) }
    let panel = AnsweringPanel()
    var answer: NSApplication.ModalResponse?
    Task { answer = await runSheet(panel) }
    let answered = try await waitFor(5) { answer != nil }
    if !answered { panel.sheetParent?.endSheet(panel) }   // put up as a plain sheet, it would stay
    #expect(answer == .cancel)
}

/// In a test program a question with no window doesn't wait for someone to answer it.
@MainActor
@Test func aQuestionWithNoWindowGetsANo() {
    _ = testHome
    let alert = NSAlert()
    alert.messageText = "This test's own question"
    #expect(alert.runModal() == .abort)
}

/// A panel that, begun as a panel, answers Cancel at once, so nothing shows and no panel service runs.
private final class AnsweringPanel: NSOpenPanel {
    override func beginSheetModal(
        for window: NSWindow, completionHandler handler: @escaping (NSApplication.ModalResponse) -> Void
    ) { handler(.cancel) }
}
