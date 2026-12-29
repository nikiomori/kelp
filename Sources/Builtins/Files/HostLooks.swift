import Core
import Foundation
import KelpKit
import Quartz

/// The copies on this Mac that Quick Look shows of files that aren't here: a host's in the Files panel, and those in an
/// archive on its tab. The panel waits while the one looked at is copied.
@MainActor
final class HostLooks {
    private let fetch: @MainActor (String) async -> String?
    /// Called when the file waited for is here.
    private let came: @MainActor () -> Void
    private var copies: [String: URL] = [:]
    /// The file on show, which a copy that comes later may no longer be of.
    private var wanted: String?
    private(set) var copying: Task<Void, Never>?

    init(
        fetch: @escaping @MainActor (String) async -> String?,
        came: @escaping @MainActor () -> Void = HostLooks.refreshPanel
    ) {
        (self.fetch, self.came) = (fetch, came)
    }

    convenience init(app: AppModel) {
        self.init { path in
            await HostCopy.fetch(FilesFetch(path: path), from: RemoteHost.containing(path)?.remote.host, in: app)
        }
    }

    /// Has the panel ask again for the file it waits for.
    static func refreshPanel() {
        guard QLPreviewPanel.sharedPreviewPanelExists() else { return }
        QLPreviewPanel.shared().refreshCurrentPreviewItem()
    }

    /// The copy of the file at `path`, a path in a remote project's folder here. nil while it is on its way.
    func copy(of path: String) -> URL? {
        if wanted != path {
            wanted = path
            copying?.cancel()
            copying = copies[path] == nil ? Task { await bring(path) } : nil
        }
        return copies[path]
    }

    /// Copies the file once the selection has rested on it: ↓ held down passes many files by.
    private func bring(_ path: String) async {
        do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
        guard let copy = await fetch(path) else { return }
        copies[path] = URL(fileURLWithPath: copy)
        if wanted == path { came() }
    }

    /// Forgets the copies, so the next look reads the files as they are on the host by then.
    func forget() {
        copying?.cancel()
        (copies, wanted, copying) = ([:], nil, nil)
    }
}
