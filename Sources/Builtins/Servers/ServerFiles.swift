import AppKit
import Core
import DesignKit
import EditorKit
import KelpKit
import Quartz
import SwiftUI

/// A server's files, on its page: the Files panel's tree on the left, from "/" down, and the file beside it. A folder
/// is read when it opens and again with ⌘R, over the connection that is open; nothing there can be changed from here.
@MainActor
final class ServerFiles: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate, NSSearchFieldDelegate {
    /// The tree's width, and a narrow tab's: one under `narrow`.
    private static let wide: CGFloat = 300, narrow: CGFloat = 900
    private static let places = "servers.filePlaces"

    let app: AppModel, host: String
    /// Opens the connection, when the user asks.
    private let connect: @MainActor () -> Void
    var tree = HostTree()
    /// Who is signed in there, and when a folder was last read.
    private(set) var user = "", read: Date?
    private(set) var connected = false
    /// The first read and a jump to a path (tests wait for it).
    private(set) var going: Task<Void, Never>?

    let outline = FilesOutline()
    let search = NSSearchField.filter(placeholder: String(localized: "Search or type a path"))
    private(set) lazy var pane = ServerFilePane(app: app, host: host)
    let card = HoverPopover()
    lazy var quickLook = QuickLookList { [weak self] in
        self?.pane.copy.map { URL(fileURLWithPath: $0) }
    } key: { [weak self] event in
        guard event.type == .keyDown, [125, 126].contains(event.keyCode) else { return false }
        self?.outline.keyDown(with: event)
        return true
    }
    /// The open folders before the names were narrowed, to open again after.
    var openBefore: [HostNode] = []
    let walking = Debounce()
    /// True while the rows are reloaded and selected by the page itself, not by the user.
    var settling = false

    private let scroll = NSScrollView(), free = NSTextField.label("", font: .ui(TextSize.caption, weight: .medium))
    private let foot = NSView()
    let state = EmptyStateView()
    private let wait = LoadingView(rows: true, rowHeight: Metrics.row)
    private lazy var treeWidth = scroll.widthAnchor.constraint(equalToConstant: Self.wide)

    init(app: AppModel, host: String, connect: @escaping @MainActor () -> Void) {
        (self.app, self.host, self.connect) = (app, host, connect)
        super.init(frame: .zero)
        setUpTree()
        let more = IconButton(
            .symbol("ellipsis.circle"), tip: String(localized: "More Actions"), target: self,
            action: #selector(showMore(_:)))
        let left = EditorGround(app)
        let bar = Bar.panel([search], [more], stretching: search)
        _ = outline.plainList("f", in: scroll)
        setUpFoot()
        left.pin(stacked(bar, scroll, foot))
        state.place(in: left, under: bar)
        wait.place(in: left, under: bar)
        let line = NSBox()
        line.boxType = .separator
        for view in [left, line, pane] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            view.topAnchor.constraint(equalTo: topAnchor).isActive = true
            view.bottomAnchor.constraint(equalTo: bottomAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            left.leadingAnchor.constraint(equalTo: leadingAnchor), treeWidth,
            line.leadingAnchor.constraint(equalTo: left.trailingAnchor),
            line.widthAnchor.constraint(equalToConstant: 1),
            pane.leadingAnchor.constraint(equalTo: line.trailingAnchor),
            pane.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        track(owner: self) {
            app.fileIcons.revision
        } changed: { [weak self] _ in
            self?.reloadRows()
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func setUpFoot() {
        free.translatesAutoresizingMaskIntoConstraints = false
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        foot.addSubview(free)
        foot.addSubview(line)
        NSLayoutConstraint.activate([
            foot.heightAnchor.constraint(equalToConstant: TextSize.of(Metrics.rowTwoLine)),
            line.topAnchor.constraint(equalTo: foot.topAnchor), line.heightAnchor.constraint(equalToConstant: 1),
            line.leadingAnchor.constraint(equalTo: foot.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: foot.trailingAnchor),
            free.leadingAnchor.constraint(equalTo: foot.leadingAnchor, constant: Metrics.inset),
            free.trailingAnchor.constraint(lessThanOrEqualTo: foot.trailingAnchor, constant: -Metrics.inset),
            free.centerYAnchor.constraint(equalTo: foot.centerYAnchor)
        ])
    }

    override func layout() {
        let isNarrow = bounds.width < Self.narrow
        treeWidth.constant = isNarrow ? Metrics.inspectorNarrowest : Self.wide
        pane.narrow = isNarrow
        super.layout()
    }

    // MARK: reading

    /// Takes a reading of the server: whether it is connected and what its disk has left. The first time it is, the
    /// tree opens where it was left.
    func show(_ stats: HostStats?) {
        if let stats, let left = ServerReading.free(stats), let total = stats.diskTotal {
            free.stringValue = String(localized: "\(left) free of \(ServerReading.amount(total, like: total))")
        }
        let was = connected
        connected = stats?.connected == true
        guard connected, !was else { return }
        if tree.isEmpty { go(to: nil) } else { refresh() }
    }

    /// Opens the tree at `path`. Without one, where it was left, or else at the home folder there.
    func go(to path: String?) {
        going?.cancel()
        let place = path ?? Self.place(host) ?? "~"
        state.show(nil)
        if tree.isEmpty { wait.wait(String(localized: "Listing the files…")) }
        going = Task { [weak self, app, host] in
            var found = await app.tryCall(HostFoldersRead(host: host, path: place, above: true))
            if path == nil, place != "~", found.value == nil, !Task.isCancelled {   // the place is gone there
                found = await app.tryCall(HostFoldersRead(host: host, path: "~", above: true))
            }
            guard let self, !Task.isCancelled else { return }
            await wait.settled()
            wait.show(nil)
            guard let listing = found.value else {
                if !tree.isEmpty { return Banner.show(found.error ?? "", style: .error) }
                let again = ClosureButton(title: String(localized: "Try Again")) { [weak self] in self?.go(to: path) }
                return state.showError(
                    String(localized: "Couldn’t List the Files"), text: found.error, buttons: [again])
            }
            take(listing)
            reveal(listing.path)
        }
    }

    /// Reads `folders` again, each in turn, and shows what they hold now.
    /// Limit: one trip to the server for each, so many open folders take a moment.
    func list(_ folders: [String]) async {
        for folder in folders {
            guard let listing = await app.call(HostFoldersRead(host: host, path: folder)) else { return }
            take(listing)
        }
    }

    /// Reads the open folders and the open file again (⌘R, and once the connection is back).
    func refresh() {
        guard connected else { return }
        let open = ["/"] + openFolders.map(\.path)
        going = Task {
            await list(open)
            if let node = pane.node.flatMap({ tree.node($0.path) }) { self.open(node) }
        }
    }

    private func take(_ listing: HostListing) {
        tree.take(listing)
        (user, read) = (listing.user, .now)
        reloadRows()
    }

    /// Shows a file in the pane and remembers the place.
    func open(_ node: HostNode) {
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible { previewNext() }
        Self.remember(node.path, host)
        pane.open(node, user: user, connected: connected, read: read, connect: connect)
    }

    /// Moves an open preview on to the file just chosen, once it is here.
    private func previewNext() {
        Task {
            await pane.opening?.value
            QLPreviewPanel.shared().reloadData()
        }
    }

    // MARK: the place

    /// Where the tree was left on each server: a view's preference, kept on this Mac.
    static func place(_ host: String) -> String? {
        (UserDefaults.standard.dictionary(forKey: places) as? [String: String])?[host]
    }
    static func remember(_ path: String, _ host: String) {
        var all = UserDefaults.standard.dictionary(forKey: places) as? [String: String] ?? [:]
        all[host] = path
        UserDefaults.standard.set(all, forKey: places)
    }

    // MARK: keys

    /// ⌘R reads the folders again and ⌘Y previews, while the tree or the file has the keys.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
            (window?.firstResponder as? NSView)?.isDescendant(of: self) == true
        else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers {
        case "r": refresh()
        case "y": preview()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    /// Quick Look of the file chosen, once its copy is here.
    func preview() {
        Task {
            await pane.opening?.value
            if pane.copy == nil { NSSound.beep() } else { quickLook.toggle() }
        }
    }
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        // Quick Look asks the responder chain on the main thread; its informal protocol isn't annotated.
        MainActor.assumeIsolated { quickLook.control(panel) }
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        // On the main thread, as above.
        MainActor.assumeIsolated { quickLook.control(panel, false) }
    }
}

/// The editor's own ground under the tree and the file, so they stand on one colour, as the inspector and a file's tab
/// do.
final class EditorGround: NSView {
    init(_ app: AppModel) {
        super.init(frame: .zero)
        wantsLayer = true
        track(owner: self) {
            app.themes.editorRevision
        } changed: { [weak self] _ in
            self?.needsDisplay = true
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = CodeEditor.page.background.cgColor }
}

/// The server's files in its SwiftUI page. The view is the page's, so its tree and its file stay while the overview
/// shows.
struct ServerFilesPage: NSViewRepresentable {
    let files: ServerFiles, stats: HostStats?
    func makeNSView(context: Context) -> ServerFiles { files }
    func updateNSView(_ files: ServerFiles, context: Context) { files.show(stats) }
}
