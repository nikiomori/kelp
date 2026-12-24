// The main window has two places: the projects with their agents, and one a built-in brings (the browser). One key goes
// between them (`Workbench.switchPlace`), and each stays as it was left.
import AppKit
import Core
import DesignKit
import WorkbenchKit

/// A place that fills the main window instead of the projects.
@MainActor
package protocol WindowPlace: AnyObject {
    var view: NSView { get }
    /// What is in front there, which a tab's commands act on.
    var front: TabContent? { get }
    /// Whether a window of its own has the keys: the commands are for it then, whatever the main one shows.
    var hasKeys: Bool { get }
    /// Where a card over what is in front shows.
    var pane: NSView { get }
    func focus()
    /// What a command of the shell's does in this place ("New Tab" for ⌘T), or nil when it does nothing here.
    func name(of command: String) -> String?
    func run(_ command: String)
    /// Its tabs for ⌃Tab: the one in front, then the others from the one seen last.
    var recent: [(id: String, name: String, site: String, icon: NSImage)] { get }
    /// Brings one of them in front.
    func show(_ tab: String)
    /// Opens a web page another app sent.
    func open(fromApp address: String)
    /// Opens it in a window of its own instead, when the user chose that. Returns whether it did.
    func openAlone(_ address: String) -> Bool
    /// The chat it shows beside what is in front: the user sees it, so nothing has to say it's news.
    var chat: String? { get }
    /// The shell's tabs it holds: an unsaved file among them is saved before Kelp quits.
    var held: [TabContent] { get }
    /// A tab of the shell's that it may show has another address now (a chat that started over), or none: it closed.
    func replace(_ uri: String, with new: String?)
    /// The user goes to the projects now, before the place leaves the window, or is back.
    func away(_ gone: Bool)
}

@MainActor
extension Workbench {
    /// Whether what the user does now is for the place, not for the projects or a window of its own.
    var placeInFront: Bool { inPlace && keyMini == nil && keyPageWindow == nil && !inOwnWindow(workspaceId) }

    /// Whether a command is for the place: it is in front, or a window of its own has the keys.
    var placeHasKeys: Bool { place?.hasKeys == true || placeInFront }

    /// Makes what the address of one of the shell's tabs shows (a chat, a file), for a place to show too.
    package func content(of uri: String) -> TabContent? { app.extensions.tabProvider(for: uri)?.make(uri) }

    /// Goes to the other place.
    package func switchPlace() {
        if inPlace { return leavePlace() }
        guard let made = place ?? app.extensions.all.place?(), let window else { return NSSound.beep() }
        place = made
        inPlace = true
        window.show(place: made)
        made.away(false)
        window.window?.makeKeyAndOrderFront(nil)
        app.publishUIState()
    }

    /// Opens a web page another app sent: in the browser, or as a tab while no built-in brings one.
    func open(fromApp address: String) {
        revealMain()
        if let make = app.extensions.all.place {   // none while the built-in that brings it is off
            let there = place ?? make()
            place = there
            if there.openAlone(address) { return }
            if !inPlace { switchPlace() }
        }
        if inPlace, let place { place.open(fromApp: address) } else { open(address) }
        window?.window?.makeKeyAndOrderFront(nil)
    }

    /// Goes back to the projects, as they were left.
    package func leavePlace() {
        guard inPlace else { return }
        inPlace = false
        place?.away(true)
        window?.show(place: nil)
        app.publishUIState()
    }

    /// How far from the window's left edge a place's first row starts: after the traffic lights.
    package var titleBarStart: CGFloat { (window?.lightsEnd ?? 0) + Metrics.inset }

    /// The card a place shows its content on, as the projects' tabs stand on theirs.
    package func placeCard() -> NSView {
        let card = Card()
        track(owner: card) { [app] in
            app.themes.look
        } changed: { [weak card] in
            card?.look = $0
        }
        return card
    }

    /// Whether the menu item of `command` can be chosen in the place; nil leaves it to the command.
    func placeAllows(_ command: String) -> Bool? {
        guard placeInFront else { return nil }
        if place?.name(of: command) != nil { return true }
        // Save hands its key, ⌘S, on to the sidebar where nothing saves.
        if ["view.switchAppearance", "editor.save"].contains(command) { return nil }
        let projects = [
            "editor.", "view.", "terminal.", "markdown.", "files.", "scripts.", "workbench.toggle", "agents.sideBySide"
        ]
        return projects.contains(where: command.hasPrefix) ? false : nil
    }

    /// The window bar's way to the place, while a built-in brings one.
    func placeButton() -> NSButton {
        let button = NSButton.titlebar("safari", String(localized: "Browser"), tip: "")
        button.onClick = { [weak self] in self?.switchPlace() }
        track(owner: button) { [app] in
            Values(app.extensions.all.place != nil, app.extensions.keyText("browser.switch"))
        } changed: { [weak self, weak button] _ in
            guard let self else { return }
            button?.isHidden = app.extensions.all.place == nil
            button?.toolTip = app.extensions.hint(String(localized: "Browser"), "browser.switch")
            if app.extensions.all.place == nil { leavePlace() }
        }
        return button
    }

    /// Starts a chat on a project's own screen with its first prompt, and stays where the user is.
    package func startChatBehind(repo: String, prompt: String) async -> Session? {
        guard let kind = app.catalog.startable, let project = app.repo(repo),
            let screen = mainWorkspace(of: project, among: app.openWorkspaces)
                ?? app.openWorkspaces.first(where: { $0.repoId == repo })
        else { return nil }
        var create = sized(SessionCreate(worktreeId: screen.id, agent: kind, prompt: prompt))
        create.kelpProfile = app.arrangement.chatProfile(in: screen.id)
        let chat = await app.call(create)
        if let chat { app.upsert(chat) }
        return chat
    }
}

extension MainWindowController {
    /// Puts `place` over the window's surface, or takes it away. The projects are only hidden meanwhile: nothing in
    /// them moves, and the keys go back to what had them.
    func show(place: WindowPlace?) {
        guard let window, let root = window.contentView else { return }
        guard let place else {
            shownPlace?.removeFromSuperview()
            shownPlace = nil
            behindPlace.forEach { $0.isHidden = false }
            behindPlace = []
            followLights()
            if let keysBefore, keysBefore.window === window, window.makeFirstResponder(keysBefore) { return }
            return app.workbench.focusTab()
        }
        if peeking != nil { endPeek(animated: false) }
        keysBefore = window.firstResponder as? NSView
        behindPlace = root.subviews.filter { !$0.isHidden && !($0 is Backdrop) && !Banner.isStack($0) }
        behindPlace.forEach { $0.isHidden = true }
        shownPlace = place.view
        root.addSubview(place.view)
        Banner.keepOver(place.view, in: root)
        place.view.frame = root.bounds
        place.view.autoresizingMask = [.width, .height]
        followLights()
        place.focus()
    }
}
