import AppKit
import Core
import KelpKit
import WorkbenchKit

/// Pages agents published on claude.ai, open in Kelp from the copy Kelp keeps: which do, and what their tab is called.
/// Nothing here needs the user signed in to claude.ai in Kelp.
@MainActor
enum ClaudePages {
    static let scheme = "claudepage"

    /// Whether the page opens in a tab. The rest open in the user's browser: a page with no copy on this Mac, a Claude
    /// Docs page, and one that keeps data on claude.ai, which a copy doesn't have.
    static func opens(_ item: ArtifactItem) -> Bool {
        PageCopies.has(item) && PageCopies.syncs(item) && item.needsSite != true
    }

    /// The tab of the page whose copy is in `folder`, the artifact's.
    static func uri(folder: String) -> String {
        scheme + ":" + (folder.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? folder)
    }
    static func uri(_ item: ArtifactItem) -> String? {
        item.preview.map { uri(folder: ($0 as NSString).deletingLastPathComponent) }
    }
    static func folder(_ uri: String) -> String { TabURI.body(uri).removingPercentEncoding ?? TabURI.body(uri) }

    /// The page as the artifacts list has it, once that list is here.
    static func item(folder: String, in app: AppModel) -> ArtifactItem? {
        guard let workspace = app.worktree(holding: folder)?.id else { return nil }
        return app.latest(ArtifactsEvent.self, workspace)?.items.first {
            $0.url != nil && ($0.preview as NSString?)?.deletingLastPathComponent == folder
        }
    }

    /// Whether it is a canvas, which can be changed by hand. An ordinary page takes comments only.
    static func isCanvas(_ item: ArtifactItem?) -> Bool { item?.type == Artifacts.Kind.design.rawValue }
    static func kind(_ item: ArtifactItem?) -> String {
        guard let kind = item.flatMap({ Artifacts.Kind(rawValue: $0.type) }) else { return String(localized: "Page") }
        return ArtifactBar.look(kind).name
    }
    static func icon(_ item: ArtifactItem?) -> NSImage? {
        item.flatMap { Artifacts.Kind(rawValue: $0.type) }.flatMap(ArtifactBar.icon) ?? .symbol("doc.richtext")
    }

    /// Where the page is and when an agent last published it, and that its copy here lacks pictures or styles.
    static func place(_ item: ArtifactItem?) -> String {
        guard let item else { return String(localized: "On claude.ai") }
        let day = Date(timeIntervalSince1970: item.modified ?? item.created)
            .formatted(.dateTime.month(.abbreviated).day())
        let place = String(localized: "On claude.ai · \(day)")
        return item.copy == .partial ? place + " · " + PageCopies.state(item) : place
    }

    /// What the mark of claude.ai beside a page's name says.
    static func mark(_ item: ArtifactItem) -> String {
        opens(item) ? String(localized: "On claude.ai") : String(localized: "On claude.ai: opens in your browser")
    }

    /// Opens the page in the user's browser, where they may be signed in to claude.ai.
    static func openInBrowser(_ item: ArtifactItem) {
        if let url = URL(string: item.target), url.scheme == "https" { PreviewLinks.openOutside(url) }
    }
}
