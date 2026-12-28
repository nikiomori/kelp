import AppKit
import Core
import DesignKit
import KelpKit
import UniformTypeIdentifiers
import WorkbenchKit

/// What can be done with a file on a server from its page. Nothing here changes anything there.
@MainActor
enum HostFileActions {
    static func openInTab(_ app: AppModel, _ host: String, _ node: HostNode) {
        Task {
            if let file = await app.call(HostFileRead(host: host, path: node.path)) {
                app.workbench.open(TabURI.file(file.copy))
            }
        }
    }

    /// A shell in `folder` on the host.
    static func openTerminal(_ app: AppModel, _ host: String, folder: String) {
        ServerActions.runOnServer(
            app, host, command: "cd \(ShellQuote.word(folder)); exec \"${SHELL:-/bin/sh}\" -l",
            title: (folder as NSString).lastPathComponent)
    }

    /// The file's last lines and what is written to it from now on, in a terminal.
    static func follow(_ app: AppModel, _ host: String, _ node: HostNode) {
        ServerActions.runOnServer(
            app, host, command: "tail -n 200 -f -- \(ShellQuote.word(node.path))", title: node.entry.name)
    }

    /// Asks where, then downloads.
    static func download(_ app: AppModel, _ host: String, _ node: HostNode) {
        Task {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = node.entry.name
            panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            guard await runSheet(panel) == .OK, let url = panel.url, await save(app, host, node.path, to: url) else {
                return
            }
            Banner.show(
                String(localized: "\(url.lastPathComponent) is downloaded."), style: .done,
                action: (
                    String(localized: "Reveal in Finder"), { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                ))
        }
    }

    /// Downloads the file to `url` and says whether it is there. One that takes more than a second shows a banner with
    /// Cancel while it goes; a failure says why.
    static func save(_ app: AppModel, _ host: String, _ path: String, to url: URL) async -> Bool {
        let id = UUID().uuidString, name = (path as NSString).lastPathComponent
        var cancelled = false
        let saving = Task { await app.tryCall(HostDownload(host: host, path: path, to: url.path, id: id)) }
        let notice = whileSlow {
            Banner.show(
                String(localized: "Downloading \(name) from \(host)…"),
                action: (
                    String(localized: "Cancel"),
                    {
                        cancelled = true
                        Task { await app.quiet(HostDownloadCancel(id: id)) }
                    }
                ), stays: true, until: { _ = await saving.value })
        }
        let done = await saving.value
        notice.cancel()
        if let error = done.error, !cancelled { Banner.show(error, style: .error) }
        return done.value != nil
    }
}

/// A file dragged out of a server's tree: the Finder gets it once it is downloaded to where it was dropped.
final class HostFilePromise: NSFilePromiseProvider {
    private let promise: Promise   // the provider holds its delegate weakly

    @MainActor
    init(app: AppModel, host: String, node: HostNode) {
        promise = Promise(app: app, host: host, path: node.path)
        super.init()
        fileType =
            (UTType(filenameExtension: (node.entry.name as NSString).pathExtension) ?? .data).identifier
        delegate = promise
    }

    private final class Promise: NSObject, NSFilePromiseProviderDelegate {
        let app: AppModel, host: String, path: String
        init(app: AppModel, host: String, path: String) { (self.app, self.host, self.path) = (app, host, path) }

        func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType type: String) -> String {
            (path as NSString).lastPathComponent
        }
        func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL) async throws {
            guard await HostFileActions.save(app, host, path, to: url) else { throw CocoaError(.fileWriteUnknown) }
        }
    }
}
