import AppKit
import Core
import DesignKit
import KelpKit

/// The file beside a server's tree: its name, what it is and what can be done with it over the file itself, which shows
/// as it does in a tab. What can't show says why. The file before stays until the next one is here, so the pane doesn't
/// blink from file to file.
@MainActor
final class ServerFilePane: NSView {
    private let app: AppModel, host: String
    /// The file on show, or on its way.
    private(set) var node: HostNode?
    /// Where its copy is on this Mac, once there is one (Quick Look shows it).
    private(set) var copy: String?
    private(set) var opening: Task<Void, Never>?
    /// The file's view, kept while it shows.
    private var content: TabContent?
    /// Whether the header leaves out what a narrow tab has no room for.
    var narrow = false { didSet { if narrow != oldValue, let headed { head(headed.node, plain: headed.plain) } } }
    /// The file the header names, which is the one before while the next is on its way, and whether only its name
    /// shows.
    private var headed: (node: HostNode, plain: Bool)?

    private let name = NSTextField.label(
        "", font: .ui(TextSize.row, weight: .semibold), truncation: .byTruncatingMiddle)
    private let facts = NSTextField.label("", font: .ui(TextSize.caption), color: .secondaryLabelColor)
    private let header = Bar.content([])
    /// "The last 1 MB of 84 MB", over a long file.
    private let part = NSTextField.label("", font: .ui(TextSize.caption), color: .secondaryLabelColor)
    private let partRow = NSView()
    private lazy var body = EditorGround(app)
    private let state = EmptyStateView(), wait = LoadingView()

    init(app: AppModel, host: String) {
        (self.app, self.host) = (app, host)
        super.init(frame: .zero)
        facts.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)
        partRow.pin(
            part, inset: NSEdgeInsets(top: Metrics.gapTight, left: Metrics.inset, bottom: Metrics.gapTight, right: 0))
        partRow.isHidden = true
        header.isHidden = true
        pin(stacked(bars(header, partRow), body))
        state.place(in: body)
        wait.place(in: body)
        state.show(String(localized: "No File Open"), symbol: "doc", text: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Shows `node`. Without a connection (`connected` false) it says so, with `read`, the time its folder is from, and
    /// Connect.
    func open(_ node: HostNode, user: String, connected: Bool, read: Date?, connect: @escaping @MainActor () -> Void) {
        opening?.cancel()
        self.node = node
        copy = nil
        let shown = HostFileWords.shown(node.entry)
        switch shown {
        case .locked:
            say(
                node, HostFileWords.locked(node.entry), symbol: "lock",
                text: String(localized: "You are signed in as \(user)."),
                button: ClosureButton(title: String(localized: "Open Terminal Here")) { [app, host] in
                    HostFileActions.openTerminal(app, host, folder: Self.folder(node))
                })
        case .nothing: noPreview(node)
        case .whole, .end:
            guard connected else {
                say(
                    node, String(localized: "Not Connected to \(host)"), symbol: "server.rack",
                    text: read.map {
                        String(localized: "The folder is from \($0.formatted(date: .omitted, time: .shortened)).")
                    }, button: ClosureButton(title: String(localized: "Connect"), action: connect), plain: true)
                return
            }
            opening = Task { await self.read(node, end: shown == .end) }
        }
    }

    private func read(_ node: HostNode, end: Bool) async {
        let tail = end ? HostFileWords.end : nil
        let file = await whileSlow { [weak self] in
            guard let self, self.node === node else { return }
            head(node)
            clear()
            wait.show(String(localized: "Reading it from \(self.host)…"))
        } during: {
            await app.tryCall(HostFileRead(host: host, path: node.path, tail: tail))
        }
        guard !Task.isCancelled else { return }
        guard let found = file.value else {
            return say(
                node, String(localized: "Couldn’t Read It"), symbol: "exclamationmark.triangle", text: file.error,
                button: ClosureButton(title: String(localized: "Try Again")) { [weak self] in
                    self?.opening = Task { await self?.read(node, end: end) }
                })
        }
        guard found.text || HostFileWords.previews(node.entry) else { return noPreview(node) }
        guard let view = app.extensions.all.fileView else { return }   // Files' own, which is always on
        let shown = await view(found.copy)
        guard !Task.isCancelled else { return }
        head(node)
        clear()
        copy = found.copy
        content = shown
        if end {
            let whole = bytes(node.entry.bytes, file: true), last = bytes(HostFileWords.end, file: true)
            part.stringValue = String(localized: "The last \(last) of \(whole)")
        }
        partRow.isHidden = !end
        body.pin(shown.view)
        guard end else { return }
        layoutSubtreeIfNeeded()   // the last line can't be scrolled to before the text has its size
        shown.goTo(line: .max)
    }

    /// The folder to open a terminal in for `node`: itself, or the one it's in, as a folder it can't enter is no place
    /// to start.
    static func folder(_ node: HostNode) -> String {
        node.isFolder && node.entry.readable ? node.path : (node.path as NSString).deletingLastPathComponent
    }

    private func clear() {
        content?.view.removeFromSuperview()
        content = nil
        partRow.isHidden = true
        state.show(nil)
        wait.show(nil)
    }

    private func noPreview(_ node: HostNode) {
        say(
            node, String(localized: "No Preview"),
            symbol: node.entry.kind == .file ? "doc.zipper" : "questionmark.folder",
            text: HostFileWords.noPreview(node.entry))
    }

    /// Says `title` where the file would be. `plain` leaves the file's facts and buttons out: they may be old.
    private func say(
        _ node: HostNode, _ title: String, symbol: String, text: String?, button: NSButton? = nil, plain: Bool = false
    ) {
        head(node, plain: plain)
        clear()
        state.show(title, symbol: symbol, text: text, buttons: button.map { [$0] } ?? [])
    }

    /// Names the file over it, with the buttons it has a use for.
    private func head(_ node: HostNode, plain: Bool = false) {
        headed = (node, plain)
        header.isHidden = false
        name.stringValue = node.entry.name
        facts.stringValue = plain ? "" : HostFileWords.facts(node, narrow: narrow)
        facts.toolTip = node.path
        let app = app, host = host, shown = HostFileWords.shown(node.entry)
        let download = TextButton(String(localized: "Download")) { HostCopy.download(node.path, from: host, in: app) }
        let first: TextButton? =
            switch shown {
            case .whole:
                TextButton(String(localized: "Open in Tab")) { HostFileActions.openInTab(app, host, node) }
            case .end: TextButton(String(localized: "Follow")) { HostFileActions.follow(app, host, node) }
            default: nil
            }
        let buttons = plain || shown == .locked || node.entry.kind != .file ? [] : [first, download].compactMap { $0 }
        header.set([name, facts], buttons)
    }
}
