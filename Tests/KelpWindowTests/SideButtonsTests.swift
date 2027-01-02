import AppKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

extension OneAtATime {
    /// A mouse's side buttons go Back and Forward through the tabs chosen in the main window, and the view under the
    /// pointer gets neither press nor release. The middle button, and the side buttons in another window, pass on.
    @Test func theMousesSideButtonsGoBackAndForward() async throws {
        let rig = try await AppRig(files: ["a.txt": "a\n", "b.txt": "b\n"])
        let main = MainWindowController(app: rig.app)
        defer {
            withExtendedLifetime(main) {}
            rig.done()
        }
        _ = NSApplication.shared
        rig.app.extensions.reload()
        main.showWorkspace(rig.workspace.id)
        let area = try #require(main.editors.current)
        let uris = [TabURI.file(rig.repo + "/a.txt"), TabURI.file(rig.repo + "/b.txt")]
        uris.forEach { area.open($0) }
        let tabs = try uris.map { try #require(area.layout.tab(uri: $0)?.id) }
        let front = { area.layout.focusedGroup?.selectedTab?.id }
        func press(_ button: UInt32, up: Bool = false, in window: NSWindow? = main.window) throws -> NSEvent? {
            let button = try #require(CGMouseButton(rawValue: button))
            let cg = CGEvent(
                mouseEventSource: nil, mouseType: up ? .otherMouseUp : .otherMouseDown, mouseCursorPosition: .zero,
                mouseButton: button)
            let event = try #require(cg.flatMap(NSEvent.init(cgEvent:)))
            return SideButtons.handle(event, in: window, rig.app)
        }
        #expect(front() == tabs[1])
        #expect(try press(3) == nil && front() == tabs[0])   // Back
        #expect(try press(3, up: true) == nil && front() == tabs[0])
        #expect(try press(4) == nil && front() == tabs[1])   // Forward
        #expect(try press(2) != nil && press(2, up: true) != nil)   // the middle button stays the terminal's
        #expect(try press(3, in: NSWindow()) != nil && front() == tabs[1])
    }
}
