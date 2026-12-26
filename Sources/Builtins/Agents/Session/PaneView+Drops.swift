import AppKit
import Core
import DesignKit
import KelpKit
import TerminalKit

/// Drops on an agent's pane: files, images, text and parts of a web page go into its prompt.
extension PaneView {
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let isGift = sender.draggingPasteboard.types?.contains(.chatGift) == true
        guard !isGift || takesGift else { return [] }
        dropHint.show(over: self)
        return isGift ? .generic : .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { showGift(takesGift) }
    override func draggingEnded(_ sender: NSDraggingInfo) { dropHint.hide() }

    private var takesGift: Bool { app.workbench.takers.contains(sessionId) }
    /// A ring round the pane while something its chat takes is dragged.
    func followGift() {
        track(owner: self, now: false) { [weak self] in
            self?.takesGift ?? false
        } changed: { [weak self] in
            self?.showGift($0)
        }
    }
    private func showGift(_ takes: Bool) {
        if takes { dropHint.show(over: self, as: .ring) } else { dropHint.hide() }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        if pb.types?.contains(.chatGift) == true {
            guard takesGift else { return false }
            app.workbench.gift?.give(to: sessionId)
            return true
        }
        return take(pb)
    }
    /// Puts files, an image, a page's link or words in the message.
    func take(_ pb: NSPasteboard) -> Bool {
        if pasteFiles(pb) { return true }
        var paths = pb.fileURLs.map { TerminalPaths.onHost($0.path) }
        if paths.isEmpty, let png = TerminalPaste.savedImage(pb) {
            // A picture dragged off a page comes with words, which `pasteFiles` leaves alone.
            if app.session(sessionId).map({ TerminalPaths.host($0.cwd) != nil }) ?? false {
                typeOnHost([png])
                return true
            }
            paths = [png]
        }
        // A link says its address, not its words.
        if paths.isEmpty, let text = NSURL(from: pb)?.absoluteString ?? pb.string(forType: .string) {
            insert(text)
            return true
        }
        guard !paths.isEmpty else { return false }
        attach(paths)
        return true
    }

    /// Files and an image for the message: the chat view shows them as tiles, and the terminal gets their paths.
    private func attach(_ paths: [String]) {
        if let chat { return chat.attach(paths) }
        insert(TerminalPaste.paths(paths))
        keepKeys()
    }
    /// The keys go to the message, or stay with the page that hides it.
    private func keepKeys() {
        if isHiddenOrHasHiddenAncestor { app.workbench.focusTab() } else { focus() }
    }

    /// Takes the files or the image pasted into the chat view's field; false for text, which goes in as it is.
    func pasteInChat(_ pb: NSPasteboard) -> Bool {
        giveCopiedChat()
        if let long = HostDrop.savedText(pb) {
            if app.session(sessionId).map({ TerminalPaths.host($0.cwd) != nil }) ?? false {
                typeOnHost([long])
            } else {
                attach([long])
            }
            return true
        }
        if pasteFiles(pb) { return true }
        let files = pb.fileURLs.map { TerminalPaths.onHost($0.path) }
        if !files.isEmpty {
            attach(files)
            return true
        }
        guard pb.string(forType: .string) == nil, let image = TerminalPaste.savedImage(pb) else { return false }
        attach([image])
        return true
    }

    /// ⌘V in a session on a host, for files or an image (`pasteFiles`); the terminal pastes everything else itself.
    /// Limit: Edit › Paste clicked with the mouse goes to the terminal, which types an image's path on this Mac.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if Self.isPaste(event), let ghostty, window?.firstResponder === ghostty {
            giveCopiedChat()
            if pasteFiles(.general) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }

    /// ⌘V: the key's letter, or the key where V is when the layout puts no Latin letter there (Russian's "м").
    static func isPaste(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else {
            return false
        }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        return key == "v" || (!key.allSatisfy(\.isASCII) && event.keyCode == 9)
    }

    /// The right-click menu's Paste: files and an image as `pasteFiles` takes them, the rest as the terminal pastes.
    @objc func pasteHere(_ sender: Any?) {
        giveCopiedChat()
        if !pasteFiles(.general) { ghostty?.paste(sender) }
    }

    /// Edit › Paste goes past the pane to the terminal: the menu says so first, whichever window it's for.
    func followPasteMenu() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(menuActs), name: NSMenu.willSendActionNotification, object: nil)
    }

    @objc private func menuActs(_ note: Notification) {
        guard (note.userInfo?["MenuItem"] as? NSMenuItem)?.action == #selector(NSText.paste(_:)), let ghostty,
            window?.isKeyWindow == true, window?.firstResponder === ghostty
        else { return }
        giveCopiedChat()
    }

    /// A chat's link pasted here lets this chat's agent read that chat; the terminal pastes the link itself.
    private func giveCopiedChat() { Task { [app, sessionId] in await AgentActions(app).giveCopiedChat(to: sessionId) } }

    /// In a session whose project is on a host, types the files or the image on the pasteboard by their paths there,
    /// once they are copied (`HostDrop`). Returns false for a session on this Mac, and for text, which goes as it is.
    func pasteFiles(_ pb: NSPasteboard) -> Bool {
        guard let session = app.session(sessionId), TerminalPaths.host(session.cwd) != nil else { return false }
        let files = pb.fileURLs
        if !files.isEmpty {
            typeOnHost(files.map(\.path))
            return true
        }
        guard pb.string(forType: .string) == nil, let image = HostDrop.savedImage(pb) else { return false }
        typeOnHost([image])
        return true
    }

    /// Types `paths` once the files from this Mac are on the host.
    private func typeOnHost(_ paths: [String]) {
        Task { [weak self] in await self?.insertFiles(paths) }
    }

    /// Insert File…: the file picker, as a sheet, which takes several files. A test sets `choose`, so no panel shows.
    static var choose: @MainActor (NSWindow?) async -> [URL] = { window in
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        return await runSheet(panel, on: window) == .OK ? panel.urls : []
    }

    /// Insert File…: the files chosen in the picker go in as a drop of them does. Returns what was typed.
    @discardableResult func insertFile() async -> String? {
        let urls = await Self.choose(window)
        guard !urls.isEmpty else { return nil }
        return await insertFiles(urls.map(\.path))
    }

    /// The files chosen in the picker go with the chat's message, a session on a host's once they are copied there.
    func attachFiles() async {
        let paths = await Self.choose(window).map(\.path)
        guard !paths.isEmpty else { return }
        if app.session(sessionId).map({ TerminalPaths.host($0.cwd) != nil }) ?? false {
            await insertFiles(paths)
        } else {
            attach(paths.map(TerminalPaths.onHost))
        }
    }

    /// Types files' paths as a drop of them does: here as they are (a remote project's by their paths there), and in a
    /// session on a host once the files from this Mac are copied there (`HostDrop`). Returns what was typed, nil when a
    /// copy failed (the call's banner says why).
    @discardableResult func insertFiles(_ paths: [String]) async -> String? {
        let onHost = app.session(sessionId).map { TerminalPaths.host($0.cwd) != nil } ?? false
        let text =
            onHost
            ? await HostDrop.typed(paths) { [app, sessionId] in
                await app.call(HostPaste(sessionId: sessionId, paths: $0))
            }
            : TerminalPaste.paths(paths.map(TerminalPaths.onHost))
        guard let text else { return nil }
        insert(text)
        keepKeys()
        return text
    }
}
