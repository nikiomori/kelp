import AppKit
import Core
import DesignKit

/// A host's file, of any size, saved where the user says: from a server's page, and from the tab of a file Kelp can't
/// show.
extension HostCopy {
    /// Asks where, then downloads the file at `path` on `host`.
    package static func download(_ path: String, from host: String, in app: AppModel) {
        Task {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = (path as NSString).lastPathComponent
            panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            guard await runSheet(panel) == .OK, let url = panel.url, await save(path, from: host, to: url, in: app)
            else { return }
            Banner.show(
                String(localized: "\(url.lastPathComponent) is downloaded."), style: .done,
                action: (
                    String(localized: "Reveal in Finder"), { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                ))
        }
    }

    /// Downloads the file to `url` and says whether it is there. One that takes more than a second shows a banner with
    /// Cancel while it goes; a failure says why.
    package static func save(_ path: String, from host: String, to url: URL, in app: AppModel) async -> Bool {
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
