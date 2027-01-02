// Open In and Locate: the editors this Mac has, and the menu items that show where a thing is.
import AppKit
import Core
import DesignKit
import UniformTypeIdentifiers

extension WorkspaceActions {
    /// The editors Kelp offers, by bundle id. Terminals and git clients get a folder (`folderOnly`), because Terminal
    /// would run a file as a script. `ssh` is the link scheme of an editor that opens a folder on another machine over
    /// SSH itself.
    private static let editors: [(name: String, bundle: String, folderOnly: Bool, ssh: String?)] = [
        ("VS Code", "com.microsoft.VSCode", false, "vscode"),
        ("Cursor", "com.todesktop.230313mzl4w4u92", false, "cursor"),
        ("Windsurf", "com.exafunction.windsurf", false, "windsurf"), ("Zed", "dev.zed.Zed", false, nil),
        ("Sublime Text", "com.sublimetext.4", false, nil), ("Xcode", "com.apple.dt.Xcode", false, nil),
        ("Fork", "com.DanPristupov.Fork", true, nil), ("Tower", "com.fournova.Tower3", true, nil),
        ("GitHub Desktop", "com.github.GitHubClient", true, nil), ("Terminal", "com.apple.Terminal", true, nil),
        ("iTerm", "com.googlecode.iterm2", true, nil), ("Warp", "dev.warp.Warp-Stable", true, nil)
    ]
    private static func editor(_ bundle: String) -> (name: String, bundle: String, folderOnly: Bool, ssh: String?)? {
        editors.first { $0.bundle == bundle }
    }

    /// The host and the path there of a remote project's file or folder. It is nil for a path on this Mac.
    static func onHost(_ path: String) -> (host: String, path: String)? {
        let remotes = Remotes(home: Paths.root)
        if let remote = remotes.of(path) { return (remote.host, remote.path) }
        return remotes.containing(path).map { ($0.remote.host, $0.remotePath) }
    }

    /// The editors this Mac has that can open `path`. For a path on a host, these are the editors that reach it over
    /// SSH.
    static func editors(for path: String?) -> [(name: String, bundle: String, app: URL)] {
        guard let path, onHost(path) != nil else { return installedEditors }
        return installedEditors.filter { editor($0.bundle)?.ssh != nil }
    }

    static var installedEditors: [(name: String, bundle: String, app: URL)] {
        editors.compactMap { editor in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: editor.bundle).map {
                (editor.name, editor.bundle, $0)
            }
        }
    }

    static func open(_ path: String, in bundle: String) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
            NSSound.beep()
            return
        }
        // On a host, the editor opens its own remote window over SSH (`ssh`).
        if let (host, there) = onHost(path) {
            var link = URLComponents()
            link.scheme = editor(bundle)?.ssh
            link.host = "vscode-remote"
            link.path = "/ssh-remote+" + host + there
            guard link.scheme != nil, let url = link.url else { return NSSound.beep() }
            NSWorkspace.shared.open(
                [url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            return
        }
        var target = path, dir: ObjCBool = false
        if editor(bundle)?.folderOnly == true, FileManager.default.fileExists(atPath: target, isDirectory: &dir),
            !dir.boolValue
        {
            target = (target as NSString).deletingLastPathComponent
        }
        NSWorkspace.shared.open(
            [URL(fileURLWithPath: target)], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    /// The app this Mac opens the file at `path` with, as a double-click in Finder: Pages for a .docx. Nil when Kelp
    /// is that app, for a folder, for a file on a host, and for one that would run rather than open (`runs`), unless a
    /// code editor is its app, which shows a script and doesn't start it. `opens` finds the app (a test has its own).
    package static func ownApp(
        of path: String,
        opens: @MainActor (URL) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    ) -> (name: String, app: URL)? {
        let url = URL(fileURLWithPath: path)   // it looks whether a folder is there
        guard !url.hasDirectoryPath, onHost(path) == nil, let app = opens(url),
            let bundle = Bundle(url: app)?.bundleIdentifier, bundle != Bundle.main.bundleIdentifier
        else { return nil }
        if let known = editor(bundle) { return known.folderOnly ? nil : (known.name, app) }   // Terminal would run it
        guard !runs(url) else { return nil }
        return (FileManager.default.displayName(atPath: app.path).replacing(/\.app$/, with: ""), app)
    }

    /// The endings of what starts, installs or leads to another place when it is opened, though its type doesn't say
    /// so. A web archive's scripts run as if they came from the site it names.
    private static let starting: Set<String> = [
        "command", "tool", "terminal", "workflow", "action", "pkg", "mpkg", "jar", "jnlp", "bat", "cmd", "msi", "ps1",
        "inetloc", "fileloc", "webloc", "url", "webarchive"
    ]

    /// Whether opening the file at `url` would start what is in it, as an agent or a repository may have put it there.
    package static func runs(_ url: URL) -> Bool {
        let ending = url.pathExtension.lowercased(), type = UTType(filenameExtension: ending)
        let programs: [UTType] = [.executable, .application, .shellScript, .internetLocation]
        if starting.contains(ending) || programs.contains(where: { type?.conforms(to: $0) == true }) { return true }
        // The executable bit counts only where the ending says nothing: macOS opens a document by its ending, and a
        // disk made for other systems too (exFAT) has the bit on every file.
        return type?.isDynamic != false && FileManager.default.isExecutableFile(atPath: url.path)
    }

    /// Opens the file at `path` in `app`, one `ownApp(of:)` found.
    package static func open(_ path: String, with app: URL) {
        NSWorkspace.shared.open(
            [URL(fileURLWithPath: path)], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Adds a file's own app (`ownApp(of:)`), marked as the default.
    package static func addOwnApp(
        _ own: (name: String, app: URL), for path: String, to menu: NSMenu, prefix: String = ""
    ) {
        let item = menu.add(prefix + own.name) { open(path, with: own.app) }
        item.badge = NSMenuItemBadge(string: String(localized: "default"))
        item.show(NSWorkspace.shared.icon(forFile: own.app.path).resized(16))
    }

    /// Adds "Open in VS Code"… for whatever editors this Mac has, like "Open With" in Finder: over them, a file has its
    /// own app.
    @_spi(Window) public static func addOpenIn(
        to menu: NSMenu, path: @escaping @MainActor () -> String?, prefix: String = String(localized: "Open in "),
        opens: @MainActor (URL) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    ) {
        var others = editors(for: path())
        if let file = path(), let own = ownApp(of: file, opens: opens) {
            addOwnApp(own, for: file, to: menu, prefix: prefix)
            others.removeAll { $0.bundle == Bundle(url: own.app)?.bundleIdentifier }
            if !others.isEmpty { menu.addItem(.separator()) }
        }
        for editor in others {
            let item = menu.add(prefix + editor.name) {
                guard let resolved = path() else {
                    NSSound.beep()
                    return
                }
                open(resolved, in: editor.bundle)
            }
            item.show(NSWorkspace.shared.icon(forFile: editor.app.path).resized(16))
        }
    }

    /// Adds the items that show where a thing is, the same everywhere: Reveal in Finder, Open In ›, and Copy Path, or
    /// Copy › when `copies` has more than the path to offer.
    package static func addLocate(
        to menu: NSMenu, path: String, copies: [(title: String, run: @MainActor @Sendable () -> Void)] = []
    ) {
        let host = onHost(path)
        if host == nil {   // a remote project's local folder holds only its marker, so it has no Finder item
            menu.add(String(localized: "Reveal in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
        }
        // For a path here the list is never empty: every Mac has Terminal, which opens a folder.
        if host == nil || !editors(for: path).isEmpty {
            let apps = NSMenu(), filler = OpenInMenu(path)
            apps.delegate = filler
            menu.add(String(localized: "Open In"), submenu: apps).representedObject = filler   // held by the item
        }
        guard !copies.isEmpty else {
            menu.add(String(localized: "Copy Path")) { copyPath(path) }
            return
        }
        let list = NSMenu()
        list.add(String(localized: "Path")) { copyPath(path) }
        for copy in copies { list.add(copy.title, copy.run) }
        menu.add(String(localized: "Copy"), submenu: list)
    }

    /// Copies where a file or a folder is: its path, or host:path for a remote project's, as scp and rsync name it.
    @_spi(Window) public static func copyPath(_ path: String) {
        copyText(onHost(path).map { "\($0.host):\($0.path)" } ?? path)
    }
}

/// Fills Open In as it opens: asking macOS for the apps and their icons takes longer than a right-click may.
@MainActor
private final class OpenInMenu: NSObject, NSMenuDelegate {
    private let path: String
    init(_ path: String) { self.path = path }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        WorkspaceActions.addOpenIn(to: menu, path: { [path] in path }, prefix: "")
    }
}
