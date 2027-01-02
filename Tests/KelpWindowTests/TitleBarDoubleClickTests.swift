import AppKit
import TestSupport
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// A double-click on the title bar's empty part does what System Settings › Desktop & Dock says, as in other apps.
@MainActor struct TitleBarDoubleClickTests {
    @Test(arguments: [
        ("Maximize" as String?, TitleBarWindow.DoubleClick.zoom), ("Fill", .zoom), (nil, .zoom),
        ("Minimize", .minimize),
        ("None", .nothing)
    ])
    func theSystemSettingSaysWhatItDoes(setting: String?, does: TitleBarWindow.DoubleClick) {
        #expect(TitleBarWindow.DoubleClick(setting: setting) == does)
    }

    /// The main window zooms on a double-click on its bar's empty part, and not on the bar's controls or under the bar.
    @Test func doubleClickingTheEmptyTitleBarZoomsTheWindow() async throws {
        _ = testHome
        let app = AppModel(builtins: Builtins.tested), main = MainWindowController(app: app)
        let window = try #require(main.window as? TitleBarWindow)
        try #require(try await waitFor(5) { window.frame.width > 1 })
        let screen = try #require(window.screen ?? NSScreen.main).visibleFrame
        window.setFrame(NSRect(x: screen.minX, y: screen.minY, width: 800, height: 500), display: true)
        window.contentView?.layoutSubtreeIfNeeded()
        let line = main.bar.convert(NSPoint(x: 0, y: main.bar.bounds.midY), to: nil).y
        let empty = try #require(
            stride(from: main.bar.convert(main.bar.bounds, to: nil).minX, to: window.frame.width, by: 4)
                .map { NSPoint(x: $0, y: line) }
                .first { window.contentView?.superview?.hitTest($0) === main.bar })
        let search = main.bar.search.convert(
            NSPoint(x: main.bar.search.bounds.midX, y: main.bar.search.bounds.midY), to: nil)
        #expect(window.isEmptyTitleBar(at: empty))
        #expect(!window.isEmptyTitleBar(at: search))
        #expect(!window.isEmptyTitleBar(at: NSPoint(x: empty.x, y: line - 60)))

        UserDefaults.standard.set("Maximize", forKey: "AppleActionOnDoubleClick")
        defer { UserDefaults.standard.removeObject(forKey: "AppleActionOnDoubleClick") }
        let click = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: empty, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: 1))
        window.sendEvent(click)
        #expect(try await waitFor(5) { window.frame.width > 800 })
        window.close()
    }
}
