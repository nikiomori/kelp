import AppKit
import Core
import DesignKit
import KelpKit
import Observation
import WebKit
import WorkbenchKit

/// A page from claude.ai in a tab. It can be read at once, from the copy Kelp keeps, with the page's own code off. Once
/// the page editor is on this Mac it takes the copy's place, with comments on any page and changes by hand on a canvas.
/// Comments and changes go to a chat, whose agent changes the page on claude.ai. A canvas's boards run as part of the
/// editor, so what is left on one goes only once the user has read it (`ClaudePageSheet`).
@MainActor @Observable
final class ClaudePageTab: NSObject, TabContent {
    let uri: String, folder: String
    let app: AppModel
    @ObservationIgnored private let room = ClaudePageRoom()
    var view: NSView { room }
    @ObservationIgnored private let bar = ClaudePageBar()
    @ObservationIgnored private let reading: WKWebView
    /// The bar and the page while it is only read.
    @ObservationIgnored private let parts: NSStackView
    @ObservationIgnored private let links: PreviewLinks
    @ObservationIgnored private let watched: Watched
    @ObservationIgnored private var editor: ClaudePageEditorView?
    /// The editor's next view, until it is ready to take the place of what is on screen.
    @ObservationIgnored private var coming: ClaudePageEditorView?
    @ObservationIgnored private(set) var facts = ClaudePageFacts()
    /// Asks before what waits on a canvas goes to an agent, and returns what the user sends.
    @ObservationIgnored var ask: (ClaudePageSheet) async -> PageNews? = { await $0.run() }
    @ObservationIgnored private var isAsking = false
    /// An ordinary page's comments that no agent has taken yet: they go with the next one.
    @ObservationIgnored private var untaken: [String] = []
    /// The turn of the chat that works on the page's comments.
    @ObservationIgnored private var turn: CommentTurn?
    /// When the page on screen was published, so a newer one is told apart.
    @ObservationIgnored private var published: Double?
    @ObservationIgnored private var opening: Task<Void, Never>?
    private(set) var item: ArtifactItem?

    var title: String { item?.title ?? String(localized: "Page") }
    var icon: NSImage? { ClaudePages.icon(item) }
    var toolTip: String? { item?.url }

    init(uri: String, app: AppModel) {
        self.uri = uri
        self.app = app
        folder = ClaudePages.folder(uri)
        links = PreviewLinks(app: app)
        reading = WKWebView(frame: .zero, configuration: .pooled())
        parts = NSStackView(views: [bar.view, reading])
        watched = Watched(.artifacts, in: app)
        super.init()
        reading.navigationDelegate = links
        reading.underPageBackgroundColor = .clear
        reading.setValue(false, forKey: "drawsBackground")   // until the page has come: its white would flash
        links.onShown = { [weak self] in
            self?.reading.setValue(true, forKey: "drawsBackground")
            self?.dropEditor()
        }
        parts.orientation = .vertical
        parts.spacing = 0
        view.pin(parts)
        room.onWidth = { [weak self] in self?.bar.width = $0 }
        bar.get.onClick = { [weak self] in self?.download() }
        bar.again.onClick = { [weak self] in self?.download() }
        bar.author.onClick = { [weak self] in self?.goToChat() }
        bar.more.onClick = { [weak self] in self?.showMenu() }
        watched.key = app.worktree(holding: folder)?.id
        track(owner: self) { [folder] in
            ClaudePages.item(folder: folder, in: app)
        } changed: { [weak self] in
            self?.take($0)
        }
        track(owner: self) {
            app.sessions.map { [$0.id, $0.title, $0.status.rawValue] }
        } changed: { [weak self] _ in
            self?.show()
            self?.followTurn()
        }
        track(owner: self) {
            app.themes.editorRevision
        } changed: { [weak self] _ in
            self?.looksChanged()
        }
        ClaudePageTabs.of(app).add(self)
        read()
        Task { await look() }
    }

    func focus() { view.window?.makeFirstResponder(editor?.web ?? reading) }
    private var hasKeys: Bool { (view.window?.firstResponder as? NSView)?.isDescendant(of: view) == true }

    func close() async -> Bool {
        opening?.cancel()
        ClaudePageTabs.of(app).remove(self)
        for shown in [editor, coming].compactMap(\.self) { shown.close(app) }
        return true
    }

    // MARK: The page

    /// Shows the copy with its own code off, as every page Kelp shows from a project.
    private func read() {
        Task {
            guard let path = await app.call(ArtifactOffline(folder: folder)),
                let page = await app.call(FilesRead(path: path))
            else { return dropEditor() }
            links.load(page.text, baseURL: URL(fileURLWithPath: path), in: reading)
        }
    }
    /// The copy is drawn, or can't be: it takes the place of an editor that is being removed.
    private func dropEditor() {
        guard facts.editor != .here, let old = editor else { return }
        let hadKeys = hasKeys
        editor = nil
        old.close(app)
        if hadKeys { focus() }
    }

    private func take(_ now: ArtifactItem?) {
        guard let now else { return }
        let time = now.modified ?? now.created, before = published
        item = now
        published = time
        show()
        guard let before, before != time else { return }
        // An agent has published the page again: it takes this one's place, unless the user has unsent changes in it.
        if editor == nil { read() } else { Task { await followChanges(reopening: true) } }
    }

    // MARK: The editor

    /// The editor is about to be removed: the copy comes back under it, and is on screen once it is drawn.
    func leaveEditor() {
        opening?.cancel()
        coming?.close(app)
        coming = nil
        facts.editor = .unknown
        facts.count(PageNews())
        show()
        guard editor != nil, parts.superview == nil else { return }
        reading.setValue(false, forKey: "drawsBackground")
        view.pin(parts)
        view.addSubview(parts, positioned: .below, relativeTo: nil)
        read()
    }

    /// Opens the editor when it is on this Mac, or offers it.
    func look() async {
        guard let state = await app.quiet(PageEditorCheck()) else { return }
        facts.editor = state.ready ? .here : .missing(bytes: state.bytes)
        show()
        if state.ready { open() }
    }

    private func download() {
        guard case .missing(let bytes) = facts.editor else {
            guard case .failed = facts.editor else { return }
            facts.editor = .unknown
            Task {
                await look()
                download()
            }
            return
        }
        facts.editor = .coming(done: 0, total: bytes)
        show()
        Task {
            let got = await app.tryCall(PageEditorGet())
            if got.value != nil { return ClaudePageTabs.of(app).arrived() }
            ClaudePageTabs.of(app).failed(got.error ?? "")
        }
    }

    /// How the download, this tab's or another's, goes.
    func hear(_ now: ClaudePageFacts.Editor) {
        guard facts.editor != .here else { return }
        facts.editor = now
        show()
        if now == .here { open() }
    }

    /// Opens the page in the editor and shows it once it is ready; until then what is on screen stays.
    private func open() {
        guard facts.editor == .here else { return }
        opening?.cancel()
        opening = Task {
            guard let page = await app.call(PageEditorOpen(folder: folder, agent: agentName, dark: isDark)) else {
                return
            }
            guard !Task.isCancelled else { return app.notify { PageEditorClose(view: page.view) } }
            facts.count(page.news)
            bring(page)
            followEarlier()
        }
    }

    /// Loads the page's next view under what is on screen, at its size and unseen, until its bar is in place.
    func bring(_ page: PageEditorOpen.Result) {
        coming?.close(app)
        let next = ClaudePageEditorView(page, height: bar.view.fittingSize.height) { [weak self] in self?.hear($0) }
        coming = next
        next.web.alphaValue = 0
        view.pin(next.web)
        view.addSubview(next.web, positioned: .below, relativeTo: nil)
        show()
    }

    private func hear(_ said: ClaudePageEditorView.Said) {
        switch said {
        case .ready:
            guard let ready = coming else { return }
            coming = nil
            let hadKeys = hasKeys
            view.subviews.filter { $0 !== ready.web }.forEach { $0.removeFromSuperview() }
            ready.web.alphaValue = 1   // in its place already: out of the window WebKit takes its page for one unseen
            editor?.close(app)
            editor = ready
            if hadKeys { focus() }
        case .here, .frame: break
        case .chat: goToChat()
        case .more: showMenu()
        case .newer:
            Task {
                guard await app.call(PageEditorShowNewer(folder: folder)) != nil else { return }
                open()
            }
        case .send: Task { await sendWaiting() }
        }
    }

    /// An ordinary page has a comment for its agent, a canvas has something new to send, or the editor is lost.
    func hear(_ event: PageEditorEvent) {
        switch event.kind {
        case .comment:
            if let text = event.text { Task { await send(text) } }
        case .waits: Task { await followChanges(reopening: false) }
        case .ended: open()
        }
    }

    /// Counts what waits to be sent. With `reopening` the page was published again, and is opened again unless it
    /// waits for the user's changes.
    private func followChanges(reopening: Bool) async {
        guard let news = await app.quiet(PageEditorChanges(folder: folder)) else { return }
        facts.count(news)
        show()
        if reopening, !news.newer { open() }
    }

    // MARK: The chat

    /// The chat that made the page, while it runs.
    private var author: Session? {
        item?.session.flatMap(app.session).flatMap { $0.status == .exited ? nil : $0 }
    }
    private var agentName: String { author.map { app.catalog.name($0.agent) } ?? String(localized: "the Agent") }

    private func goToChat() { author.map { app.workbench.focus(session: $0.id) } }

    /// Who takes a comment: the chat that made the page while it runs, else the agent on screen, asking which when
    /// there are several.
    private func taker() async -> Session? {
        if let author { return author }
        let actions = FileActions(app)
        guard !actions.agents().isEmpty else {
            actions.sendToAgent(text: "")   // with no agent, it only says how to start one
            return nil
        }
        return await actions.pickAgent()
    }

    /// Sends `text` to `agent`, and returns whether it went.
    private func deliver(_ text: String, to agent: Session) async -> Bool {
        guard await app.call(SessionSend(id: agent.id, text: text, enter: true)) != nil else { return false }
        app.workbench.showBeside(session: agent.id, of: uri)   // the page stays where it is
        return true
    }

    private func send(_ comment: String) async {
        untaken.append(comment)
        let all = untaken
        guard let agent = await taker(), await deliver(all.joined(separator: "\n\n"), to: agent) else { return }
        untaken.removeFirst(all.count)
        turn = CommentTurn(chat: agent.id)
        followTurn()
    }

    /// Puts what the agent said last under the user's comments once the chat's turn ends: until then the page says that
    /// it works on them.
    private func followTurn() {
        guard let chat = turn?.chat, turn?.ends(at: app.session(chat)?.status ?? .exited) == true else { return }
        turn = nil
        Task {
            let told = await app.quiet(SessionConversation(id: chat, limit: 1)) ?? nil
            answer(told.flatMap(CommentTurn.lastWords))
        }
    }

    /// The page may have comments sent before it was opened, with the chat's turn on them still on, or over.
    private func followEarlier() {
        guard turn == nil, untaken.isEmpty else { return }
        guard let author, CommentTurn.isOn(author.status) else { return answer(nil) }
        turn = CommentTurn(chat: author.id)
        followTurn()
    }
    /// kelpd gives a canvas no more than that the answer is in the chat.
    private func answer(_ said: String?) {
        app.notify { [folder] in PageEditorAnswer(folder: folder, text: said) }
    }

    /// Shows the user what waits on the canvas, and sends what they leave in, in the words they read.
    func sendWaiting() async {
        guard !isAsking else { return }
        isAsking = true
        defer { isAsking = false }
        guard let news = await app.call(PageEditorChanges(folder: folder)) else { return }
        facts.count(news)
        show()
        guard !news.isEmpty, let agent = await taker() else { return }
        let sheet = ClaudePageSheet(news, agent: app.catalog.name(agent.agent)), picked = await ask(sheet)
        var gone = PageEditorSent(folder: folder, comments: sheet.removed), went = false
        if let picked, await deliver(picked.message, to: agent) {
            went = true
            gone.changes = picked.changes
            gone.comments += picked.comments.map(\.id)
        }
        _ = await app.call(gone)
        if went, picked?.comments.isEmpty == false {
            turn = CommentTurn(chat: agent.id)
            followTurn()
        }
        await followChanges(reopening: went && news.newer)
    }

    // MARK: The bar

    private func show() {
        facts.kind = ClaudePages.kind(item)
        facts.place = ClaudePages.place(item)
        facts.canvas = ClaudePages.isCanvas(item)
        let chat = author
        facts.hasChat = chat != nil
        facts.agent = chat.map { app.catalog.name($0.agent) } ?? ""
        let tip = String(localized: "Show the Chat That Made It")
        facts.agentTip = chat.map { $0.title.isEmpty ? tip : "\(tip): \($0.title)" } ?? ""
        let icon = chat?.agent.flatMap { app.catalog.icon($0, size: Metrics.markMenu) }
        bar.show(facts, icon: icon)
        for shown in [editor, coming].compactMap(\.self) { shown.show(facts, icon: icon, in: view) }
    }

    private func showMenu() {
        menu()?.popUpAtPointer()
    }
    func menu() -> NSMenu? {
        guard let item else { return nil }
        let menu = NSMenu()
        ArtifactActions.addItems(to: menu, app, item, open: { _ in }, quickLook: {}, inTab: true)
        if facts.editor == .here {
            menu.addItem(.separator())
            menu.add(String(localized: "Remove Page Editor")) { [app] in
                Task { await ClaudePageTabs.of(app).removeEditor(app) }
            }
        }
        return menu
    }

    private var isDark: Bool { view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    /// Kelp's colours have changed.
    private func looksChanged() {
        let dark = isDark
        for shown in [editor, coming].compactMap(\.self) {
            app.notify { PageEditorLook(view: shown.id, dark: dark) }
        }
        show()
    }
}
