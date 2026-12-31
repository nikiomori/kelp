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
    /// Puts files, an image, a page's link or words in the message. False when it takes nothing of them. `told` hears
    /// once something is in, or that a promised file didn't come: both can be long after the drop.
    func take(_ pb: NSPasteboard, told: (@MainActor (Bool) -> Void)? = nil) -> Bool {
        if receive(pb, told) { return true }
        let given = Dropped(pb, inTerminal: chat == nil)
        put(given.files, told)
        // A link says its address, not its words.
        let words = given.files.isEmpty ? NSURL(from: pb)?.absoluteString ?? given.words : given.words
        if let words {
            insert(words)
            if given.files.isEmpty { told?(true) }
        }
        return !given.files.isEmpty || words != nil
    }

    /// Takes the files that a program writes only once they are dropped (Photos, Mail): each goes in when it is there.
    /// A browser promises a file too, beside the picture itself.
    /// Limit: nothing shows meanwhile, and a photo that is only in iCloud takes a while.
    private func receive(_ pb: NSPasteboard, _ told: (@MainActor (Bool) -> Void)?) -> Bool {
        guard pb.availableType(from: [.fileURL, .URL]) == nil,
            let promised = pb.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver],
            !promised.isEmpty, let folder = Dropped.folder()
        else { return false }
        keepKeys()   // now, as any drop does: when a file comes, the user may type elsewhere
        Self.receive(promised, folder) { [weak self, app, sessionId] file in
            if let file { return self?.add([file.path], told) ?? () }
            if let told { return told(false) }
            let name = app.session(sessionId).map(app.catalog.displayName) ?? ""
            Banner.show(String(localized: "Couldn’t add it to the message to \(name)"), style: .error)
        }
        return true
    }
    /// Has programs write what they promised into a folder, and hands over each file, or nil for one that failed. A
    /// test sets it, because AppKit does that only in a real drag.
    static var receive: @MainActor ([NSFilePromiseReceiver], URL, @escaping @MainActor (URL?) -> Void) -> Void = {
        for one in $0 {
            one.receivePromisedFiles(atDestination: $1, operationQueue: .main) { [got = $2] file, error in
                MainActor.assumeIsolated { got(error == nil ? file : nil) }   // AppKit, on the queue it was given
            }
        }
    }

    private var isOnHost: Bool { app.session(sessionId).map { TerminalPaths.host($0.cwd) != nil } ?? false }
    /// Puts files in the message and the keys with them.
    private func put(_ files: [String], _ told: (@MainActor (Bool) -> Void)? = nil) {
        guard !files.isEmpty else { return }
        keepKeys()
        add(files, told)
    }
    /// Puts files in the message, on a host once they are copied there. The keys stay where they are by then.
    private func add(_ files: [String], _ told: (@MainActor (Bool) -> Void)?) {
        guard isOnHost else {
            attach(files.map(TerminalPaths.onHost))
            told?(true)
            return
        }
        Task { [weak self] in if await self?.insertFiles(files) != nil { told?(true) } }   // else its banner says why
    }

    /// Files and an image for the message: the chat view shows them as tiles, and the terminal gets their paths.
    private func attach(_ paths: [String]) {
        if let chat { chat.attach(paths) } else { insert(TerminalPaste.paths(paths)) }
    }
    /// The keys go to the message, or stay with the page that hides it.
    private func keepKeys() {
        if isHiddenOrHasHiddenAncestor { return app.workbench.focusTab() }
        if let chat { chat.focusTaker() } else { focus() }
    }

    /// Takes the files or the image pasted into the chat view's field; false for words, which the field takes itself.
    func pasteInChat(_ pb: NSPasteboard) -> Bool {
        giveCopiedChat()
        if let long = HostDrop.savedText(pb) {
            put([long])
            return true
        }
        let given = Dropped(pb, inTerminal: false)
        put(given.files)
        return !given.files.isEmpty && given.words == nil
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
        guard isOnHost else { return false }
        let given = Dropped(pb, inTerminal: true)
        guard !given.files.isEmpty else { return false }
        put(given.files)
        if let words = given.words { insert(words) }
        return true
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
        keepKeys()
        return await insertFiles(urls.map(\.path))
    }

    /// The files chosen in the picker go with the chat's message.
    func attachFiles() async {
        let paths = await Self.choose(window).map(\.path)
        guard !paths.isEmpty else { return }
        keepKeys()
        await insertFiles(paths)
    }

    /// Gives files to the session as a drop of them does: here as they are (a remote project's by their paths there),
    /// and on a host once those from this Mac are copied there (`HostDrop`). Returns what a terminal is typed for them,
    /// nil when a copy failed (the call's banner says why).
    @discardableResult func insertFiles(_ paths: [String]) async -> String? {
        let there =
            isOnHost
            ? await HostDrop.there(paths) { [app, sessionId] in
                await app.call(HostPaste(sessionId: sessionId, paths: $0))
            }
            : paths.map(TerminalPaths.onHost)
        guard let there else { return nil }
        attach(there)
        return TerminalPaste.paths(there)
    }
}
