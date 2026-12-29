import Core
import Foundation

/// Copies a file from a host to this Mac for ⌘-click, ⌘Y and Space in Files (`files.fetch`). A copy that takes more
/// than a second (a video on a slow link) shows a banner, "Copying screen.mov from devbox…", with Cancel, which goes
/// once the copy is done; a quicker one opens as before, without a word.
/// Limit: Cancel stops the wait and nothing opens, while kelpd's copy runs on to its end.
@MainActor
package enum HostCopy {
    /// Waits as long as a copy goes before its banner shows: a second (tests wait on their own).
    static var quiet: @MainActor () async throws -> Void = { try await Task.sleep(for: .seconds(1)) }

    /// Returns the copy's path here, or nil when the copy failed (a banner says why) or was cancelled. Without `host`
    /// (a file already here) nothing is shown.
    package static func fetch(_ method: FilesFetch, from host: String?, in app: AppModel) async -> String? {
        await copy((method.path as NSString).lastPathComponent, from: host) { await app.call(method) }
    }

    static func copy(_ name: String, from host: String?, _ run: @escaping @MainActor () async -> String?) async
        -> String?
    {
        let copying = Task { await run() }
        guard let host else { return await copying.value }
        let notice = Task {
            try await quiet()
            Banner.show(
                String(localized: "Copying \(name) from \(host)…"),
                action: (String(localized: "Cancel"), { copying.cancel() }), stays: true,
                until: { _ = await copying.value })
        }
        let copied = await copying.value
        notice.cancel()   // a quick copy: no banner
        return copied
    }
}
