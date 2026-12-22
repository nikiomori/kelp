import AppKit
import Core

/// What a row of an artifact page does in another built-in's list (`Contributions.pages`): opens it, and its
/// right-click menu. Both take the workspace the row is in.
package struct ListedPages {
    package let open: @MainActor (ArtifactItem, _ workspace: String?) -> Void
    package let menu: @MainActor (ArtifactItem, _ workspace: String?) -> NSMenu
    package init(
        open: @escaping @MainActor (ArtifactItem, _ workspace: String?) -> Void,
        menu: @escaping @MainActor (ArtifactItem, _ workspace: String?) -> NSMenu
    ) {
        self.open = open
        self.menu = menu
    }
}
