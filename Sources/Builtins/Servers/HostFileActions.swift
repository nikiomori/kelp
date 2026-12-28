import AppKit
import Core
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
            guard await HostCopy.save(path, from: host, to: url, in: app) else { throw CocoaError(.fileWriteUnknown) }
        }
    }
}
