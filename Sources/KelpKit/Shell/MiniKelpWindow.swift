import AppKit
import Core
import DesignKit

/// A file opened from Finder, in a small window of its own: the file's tab and nothing else (`Workbench.openMini`).
/// Its title bar is a Mac document's (the proxy icon, the dot for unsaved changes, the folders under the title), and
/// its one button moves the file into the main window: into the project that holds it, or into the folder's project,
/// added first.
@MainActor
@_spi(Window)
public final class MiniKelpWindow: NSWindowController, NSWindowDelegate, NSMenuItemValidation, NSToolbarDelegate {
    let content: TabContent
    let path: String
    private let app: AppModel
    private let button: TextButton
    /// Where the file belongs, followed as projects come and go: it names the button and gives the subtitle.
    private(set) var home: FileHome

    init(app: AppModel, content: TabContent, path: String) {
        self.app = app
        self.content = content
        self.path = path
        home = app.workbench.home(of: path)
        button = TextButton("")
        let made = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: made)
        made.isReleasedWhenClosed = false
        made.delegate = self
        made.contentMinSize = NSSize(width: 360, height: 240)
        made.tabbingIdentifier = "kelp.mini"
        made.representedURL = URL(fileURLWithPath: path)
        let root = NSView()
        root.pin(content.view)
        made.contentView = root
        // The button is the toolbar's one item. A toolbar also puts the subtitle under the title, not after it.
        let toolbar = NSToolbar(identifier: "kelp.mini")
        toolbar.delegate = self
        made.toolbar = toolbar
        made.toolbarStyle = .unifiedCompact
        button.onClick = { [weak self] in self.map { app.workbench.moveToProject($0) } }
        track(owner: self) { [weak content] in
            content.map(TabLook.init)
        } changed: { [weak self] look in
            guard let look else { return }
            self?.window?.title = look.title
            self?.window?.isDocumentEdited = look.isEdited
        }
        track(owner: self) {
            app.workbench.home(of: path)
        } changed: { [weak self] in
            self?.show($0)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The size the first Mini window opens at; later ones open at the size the last one had.
    static let size = NSSize(width: 720, height: 560)
    /// The name the last Mini window's frame is kept under (per Mac); a new one takes its size from it.
    private static let frameName = "kelp.mini"

    private func show(_ home: FileHome) {
        self.home = home
        window?.subtitle = home.trail
        let name = (home.folder as NSString).lastPathComponent
        if let id = home.workspace, let worktree = app.worktree(id) {
            button.title = String(localized: "Show in Kelp")
            // A copy, sized for the button: the icon itself is the sidebar's too.
            let icon = ProjectIcon.image(for: app.repo(worktree.repoId)?.path ?? home.folder, app: app)
            button.image = icon.copy() as? NSImage
            button.image?.size = NSSize(width: Metrics.iconPoint, height: Metrics.iconPoint)
            button.toolTip = String(localized: "Open this file in \(name), in Kelp’s window")
        } else {
            button.title = String(localized: "Open \(name)")
            button.image = .symbol("folder", String(localized: "Folder"))
            button.toolTip = String(localized: "Add \(home.folder) to Kelp as a project and open this file there")
        }
        button.imagePosition = .imageLeading
    }

    private static let items: [NSToolbarItem.Identifier] = [.flexibleSpace, .init("move")]
    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { Self.items }
    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { Self.items }
    public func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar: Bool
    ) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        item.view = button
        return item
    }

    /// Opens the window: the first in the middle of the screen, a later one cascaded from `after` (or in its tabs,
    /// when the user's Mac prefers tabs). Each opens at the size the last one had.
    func open(after front: MiniKelpWindow?) {
        guard let window else { return }
        window.setFrameUsingName(Self.frameName)
        if let behind = front?.window, Self.joinsTabs(NSWindow.userTabbingPreference, fullScreen: behind.isFullScreen) {
            behind.addTabbedWindow(window, ordered: .above)
        } else if let behind = front?.window {
            window.setFrameTopLeftPoint(
                behind.cascadeTopLeft(from: NSPoint(x: behind.frame.minX, y: behind.frame.maxY)))
        } else {
            window.center()
        }
        window.keepOnScreen()   // the size the last one had, on a larger display, or cascaded past the bottom
        showWindow(nil)
        content.focus()
    }

    /// Whether a new Mini window opens as a tab of the one in front, as a document does in TextEdit: always when the
    /// Mac prefers tabs (System Settings › Desktop & Dock), or while that window is full screen when it prefers them
    /// in full screen.
    static func joinsTabs(_ preference: NSWindow.UserTabbingPreference, fullScreen: Bool) -> Bool {
        preference == .always || preference == .inFullScreen && fullScreen
    }

    /// Whether the window has the keys, as AppKit last said (a test's window never gets them from the system).
    private(set) var hasKeys = false
    public func windowDidBecomeKey(_ notification: Notification) { hasKeys = true }
    public func windowDidResignKey(_ notification: Notification) { hasKeys = false }
    public func windowDidEndLiveResize(_ notification: Notification) { window?.saveFrame(usingName: Self.frameName) }

    /// The close button and ⌘W: the file's tab asks about unsaved changes (a sheet on this window) before it goes.
    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        closeAsking()
        return false
    }
    @_spi(Window) public func closeAsking() {
        Task {
            guard await content.close() else { return }
            dismiss()
        }
    }

    /// Closes the window without asking, once its file is put away or has moved into the main window.
    func dismiss() {
        app.workbench.miniWindows.removeAll { $0 === self }
        window?.close()
    }

    /// Window › Merge All Windows: puts every Mini window in this one's tabs.
    @objc @_spi(Window) public func mergeMiniWindows(_ sender: Any?) {
        guard let window else { return }
        for other in app.workbench.miniWindows where other !== self {
            guard let tab = other.window, window.tabbedWindows?.contains(tab) != true else { continue }
            window.addTabbedWindow(tab, ordered: .above)
        }
    }
    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(mergeMiniWindows(_:)) else { return true }
        let tabs = window?.tabbedWindows?.count ?? 1
        return app.workbench.miniWindows.count > tabs
    }
}

extension NSWindow {
    var isFullScreen: Bool { styleMask.contains(.fullScreen) }
}
