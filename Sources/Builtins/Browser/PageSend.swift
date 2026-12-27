// What a right click on a page sends to an agent: a picture, a link, the selected words or the page, with what the user
// writes about it in the field under it (PageWords.swift).
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit
import os

/// A part of a page that goes to an agent.
enum PageBit: Equatable {
    case page, words(String), link(String)
    /// By its address, or "" when that isn't one to fetch it from.
    case picture(String)
    /// What is in the frame the user dragged (PageCut.swift).
    case part
    /// The errors of a page from this Mac (PageErrors.swift).
    case errors([PageError])

    /// What the page's script calls what is under the pointer (`PageSpot.script`).
    var name: String {
        switch self {
        case .page: "page"
        case .words: "words"
        case .link: "link"
        case .picture: "image"
        case .part: "part"
        case .errors: "errors"
        }
    }
}

// MARK: its rows

extension BrowserTab {
    /// Adds the rows that send `bit` to an agent, with a line over and under them where `menu` goes on.
    func addSend(_ bit: PageBit, to menu: NSMenu, over: Bool = false, under: Bool = false) {
        let part = NSMenu()
        addSendRows(bit, to: part)
        guard !part.items.isEmpty else { return }
        if over { menu.addItem(.separator()) }
        for row in part.items {
            part.removeItem(row)
            menu.addItem(row)
        }
        if under { menu.addItem(.separator()) }
    }
    /// The user's agent, by name, and a new chat. An agent that asks something can't take it: the words would be typed
    /// into its question.
    private func addSendRows(_ bit: PageBit, to menu: NSMenu) {
        guard let home, let web = web as? BrowserWeb else { return }
        let at = web.clicked, isFramed = web.spot.isFramed
        if let agent = home.agent {
            let name = Self.short(app.catalog.displayName(agent)), row: NSMenuItem
            if agent.status == .waiting {
                row = menu.addItem(
                    withTitle: String(localized: "\(name) Waits for Your Answer"), action: nil, keyEquivalent: "")
                row.isEnabled = false   // WebKit's menu doesn't see to it
            } else {
                row = menu.add(String(localized: "Send to \(name)…")) { [weak self] in
                    self?.words.write(
                        about: bit, to: .chat(agent.id, title: agent.displayTitle), at: at, isFramed: isFramed)
                }
            }
            row.show(app.catalog.icon(agent.agent))
        }
        if let new = AskChoices(app).newChat {
            menu.add(String(localized: "Send to a New Chat…"), symbol: "plus.bubble") { [weak self] in
                self?.words.write(about: bit, to: new, at: at, isFramed: isFramed)
            }
        }
    }

    /// A name or some words as a menu's row has room for them.
    static func short(_ words: String) -> String { words.count > 30 ? words.prefix(29) + "…" : words }
}

extension BrowserPlace {
    /// The user's agent: the chat used last, beside the pages or before them.
    var agent: Session? {
        let last = app.workbench.agentInFront?.id
        return AskChoices.open(app).first { $0.id == last }
    }

    /// Sends what the user wrote about a part of a page, with `text` as the agent gets it. They stay on the page, and
    /// are told where it went unless that chat stands beside it. Returns whether it arrived.
    func write(_ text: String, to target: AskChoices.Target) async -> Bool {
        switch target {
        case .chat(let id, let title):
            // Only now: it may have begun to ask while the picture was on its way.
            if app.session(id)?.status == .waiting {
                Banner.show(String(localized: "\(title) waits for your answer first"))
                return false
            }
            guard await app.call(SessionSend(id: id, text: text, enter: true)) != nil else { return false }
            app.uiState[AskChoices.key] = .string(target.id)
            if app.workbench.sight != .both || chat != id { sent(String(localized: "Sent to \(title)"), id) }
        case .new(let repo, let title):
            guard let made = await app.workbench.startChatBehind(repo: repo, prompt: text) else { return false }
            app.uiState[AskChoices.key] = .string("chat:" + made.id)
            sent(String(localized: "Started a chat in \(title)"), made.id)
        }
        return true
    }
    private func sent(_ words: String, _ chat: String) {
        Banner.show(
            words, style: .done,
            action: (String(localized: "Show"), { [app] in app.workbench.focus(session: chat) }))
    }
}

// MARK: what the agent gets

extension BrowserTab {
    /// nil: the part the user framed has no picture there, and nothing else says what it is.
    /// `page` is what the page was called when the user began to write, and what it said when they sent it: it may show
    /// another by now.
    func handover(
        _ typed: String, about bit: PageBit, on page: (name: String, selection: String, text: String),
        picture: PagePicture?, to target: AskChoices.Target
    ) async -> String? {
        func with(_ picked: String) -> String {
            handover(typed, about: picked, on: page.name, said: (page.selection, page.text), texts: target.texts(app))
        }
        let about: String
        switch bit {
        case .page: return with("")
        case .words(let picked): return with(picked)
        case .link(let address): about = "I mean this link on it: \(Self.shared(URL(string: address)))"
        case .picture(let address):
            let file = await picture?.path(for: target, app), from = Self.shared(URL(string: address))
            about = Self.names(picture: file, from: from, claude: target.isClaude(app))
        case .errors(let all): about = PageError.told(all)
        case .part:
            guard let file = await picture?.path(for: target, app) else { return nil }
            about = "I mean this part of it, as it looks there: \(target.isClaude(app) ? "@" : "")\(file)"
        }
        return Self.handover(typed, on: page.name, about: about)
    }

    /// Claude Code looks at the picture behind "@"; other agents open the file.
    nonisolated static func names(picture file: String?, from address: String, claude: Bool) -> String {
        guard let file else {
            return address.isEmpty
                ? "I mean a picture on it that I couldn’t get." : "I mean this picture on it: \(address)"
        }
        return "I mean this picture on it: \(claude ? "@" : "")\(file)" + (address.isEmpty ? "" : "\n(from \(address))")
    }

    nonisolated static func handover(_ words: String, on page: String, about: String) -> String {
        let name = page.split(whereSeparator: \.isNewline).joined(separator: " ")
        return "\(words)\n\nI’m on this page: \(name)\n\(about)\n(\(sitesWords))"
            .trimmingCharacters(in: .newlines)   // nothing was typed
    }
}

extension AskChoices.Target {
    @MainActor fileprivate func isClaude(_ app: AppModel) -> Bool {
        switch self {
        case .chat(let id, _): app.session(id)?.agent == Session.claudeAgent
        case .new: app.catalog.defaultAgent == Session.claudeAgent
        }
    }
    @MainActor fileprivate func project(_ app: AppModel) -> String? {
        switch self {
        case .chat(let id, _): app.worktree(app.session(id)?.worktreeId)?.repoId
        case .new(let id, _): id
        }
    }
    /// A chat whose host files can be copied to.
    @MainActor fileprivate func onHost(_ app: AppModel) -> String? {
        switch self {
        case .chat(let id, _): id
        case .new(let id, _): app.sessions.first { app.worktree($0.worktreeId)?.repoId == id }?.id
        }
    }
}

// MARK: the picture

/// A picture of a page: its file as the site has it, or how it looks there.
struct PagePicture {
    var file: (data: Data, ext: String)?, look: NSImage?

    /// The kinds agents read. Another (an SVG, a HEIC) goes as it looks on the page: redrawn from its file it could be
    /// a few points wide, or thousands.
    private static let read = [
        "public.png": "png", "public.jpeg": "jpg", "com.compuserve.gif": "gif", "org.webmproject.webp": "webp"
    ]

    /// nil when `data` is none of them: a site can answer with a page that asks to sign in.
    init?(_ data: Data) {
        let kind = CGImageSourceCreateWithData(data as CFData, nil).flatMap(CGImageSourceGetType) as String?
        guard let ext = kind.flatMap({ Self.read[$0] }) else { return nil }
        file = (data, ext)
    }
    init(look: NSImage) { self.look = look }

    /// Where the agent of `target` finds it, copied to its host first. nil: it couldn't be written or copied.
    /// Limit: the first chat ever in a project on a host has no way to get files there, and gets the address alone.
    @MainActor func path(for target: AskChoices.Target, _ app: AppModel) async -> String? {
        let folder = GivenPages.toChats(target.project(app))
        guard let here = await save(in: folder) else { return nil }
        if target.isHere(app) { return here }
        guard let session = target.onHost(app) else { return nil }
        return await app.call(HostPaste(sessionId: session, paths: [here]))?.first
    }

    /// Only this user can read it, and macOS clears the folder.
    @MainActor func save(in folder: URL) async -> String? {
        guard let (data, ext) = await bytes() else { return nil }
        return BrowserTab.keep(data, at: folder.appendingPathComponent("\(UUID().uuidString.prefix(8)).\(ext)"))
    }
    @MainActor private func bytes() async -> (Data, String)? {
        if let file { return file }
        guard let look = look?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return await Task.detached {   // a big one takes a while
            NSBitmapImageRep(cgImage: look).representation(using: .png, properties: [:]).map { ($0, "png") }
        }.value
    }
}

extension BrowserTab {
    /// The picture at `address` as the page has it, or a shot of where it stands in the web view. The site has `wait`
    /// seconds in all to give it.
    func picture(at address: String, standing place: NSRect, wait: TimeInterval = 10) async -> PagePicture? {
        // Taken at once: the page may scroll while the file comes.
        async let look = look(at: place)
        let data = await PictureFetch(web).data(address, wait: wait)
        let seen = await look
        return data.flatMap(PagePicture.init) ?? seen
    }
    /// How the page looks there, in the web view's points.
    func look(at place: NSRect) async -> PagePicture? {
        let shot = WKSnapshotConfiguration()
        shot.rect = place.intersection(web.bounds)
        guard !shot.rect.isEmpty else { return nil }
        do { return PagePicture(look: try await web.takeSnapshot(configuration: shot)) } catch {
            Logger.kelp("browser").error("a picture of a page's part: \(error)")
            return nil
        }
    }
}

/// Gets a file with the page's own session: a picture behind a sign-in comes too.
@MainActor
private final class PictureFetch: NSObject, WKDownloadDelegate {
    private static let most: Int64 = 40 << 20
    private let web: WKWebView, file: URL
    private var done: CheckedContinuation<Bool, Never>?
    private var download: WKDownload?, size: NSKeyValueObservation?
    private let late = Debounce()

    init(_ web: WKWebView) {
        self.web = web
        file = FileManager.default.temporaryDirectory.appendingPathComponent("kelp-picture-" + UUID().uuidString)
    }

    func data(_ address: String, wait: TimeInterval) async -> Data? {
        guard let url = URL(string: address), !address.isEmpty, !Task.isCancelled else { return nil }
        var request = URLRequest(url: url)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        let came = await withTaskCancellationHandler {
            await withCheckedContinuation {
                done = $0
                late.after(wait) { [weak self] in self?.stop() }
                // Not the async form: the delegate has to be there before the site answers, or WebKit cancels.
                web.startDownload(using: request) { [self] in began($0) }
            }
        } onCancel: {
            Task { @MainActor in stop() }
        }
        defer { unlink(file.path) }   // a part of it too
        guard came else { return nil }
        return Logger.kelp("browser").attempt("reading a page's picture") { try Data(contentsOf: file) }
    }
    private func began(_ download: WKDownload) {
        (self.download, download.delegate) = (download, self)
        guard done != nil else { return stop() }
        // A site needn't say how big its file is.
        size = download.progress.observe(\.completedUnitCount) { [weak self] progress, _ in
            guard progress.completedUnitCount > Self.most else { return }
            Task { @MainActor in self?.stop() }
        }
    }
    private func stop() {
        download?.cancel { [file] _ in unlink(file.path) }
        end(false)
    }
    private func end(_ came: Bool) {
        late.cancel()
        size = nil
        done?.resume(returning: came)
        done = nil
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String)
        async -> URL?
    {
        let isThere = (response as? HTTPURLResponse).map { $0.statusCode == 200 } ?? true
        guard isThere, response.expectedContentLength <= Self.most else {
            end(false)
            return nil
        }
        return file
    }
    func downloadDidFinish(_ download: WKDownload) { end(true) }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) { end(false) }
}

/// A line round the picture being sent, over the page.
@MainActor
final class PictureRing: NSView {
    private static let room: CGFloat = 4
    override var wantsUpdateLayer: Bool { true }
    private let edge = CALayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Metrics.radiusLG
        layer?.borderWidth = Metrics.hairline   // light, so the line is seen on a page of its own colour
        layer?.addSublayer(edge)
        edge.borderWidth = Metrics.lineGap
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func updateLayer() {
        layer?.borderColor = NSColor.white.cgColor
        edge.borderColor = NSColor.themeAccent.cgColor
    }
    override func layout() {
        super.layout()
        edge.frame = bounds.insetBy(dx: Metrics.hairline, dy: Metrics.hairline)
        edge.cornerRadius = Metrics.radiusLG - Metrics.hairline
    }
    func stand(round picture: NSRect) { frame = picture.insetBy(dx: -Self.room, dy: -Self.room) }
}
