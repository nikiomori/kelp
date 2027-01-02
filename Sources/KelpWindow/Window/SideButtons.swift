import AppKit
@_spi(Window) import KelpKit

/// A mouse's side buttons go Back and Forward (⌃⌘← / ⌃⌘→, `Workbench.goBack`) in the main window, as in Safari and
/// Xcode, wherever the pointer is: over a terminal they no longer reach its program as a middle click.
@MainActor
enum SideButtons {
    static func install(_ app: AppModel) {
        NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .otherMouseUp]) { event in
            handle(event, in: event.window, app)
        }
    }

    /// Button 4 goes Back and button 5 Forward as it's pressed (AppKit counts from 0, so 3 and 4), and neither press
    /// nor release reaches the view under the pointer. Any other event passes on.
    static func handle(_ event: NSEvent, in window: NSWindow?, _ app: AppModel) -> NSEvent? {
        guard [3, 4].contains(event.buttonNumber), window != nil, window === app.workbench.mainWindow else {
            return event
        }
        if event.type == .otherMouseDown { app.workbench.goBack(event.buttonNumber == 3 ? -1 : 1) }
        return nil
    }
}
