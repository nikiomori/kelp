import AppKit
import Core
import SwiftUI

/// What an artifact page does in another built-in's list (`Contributions.pages`): a row opens it and has its
/// right-click menu, and its agent's chat shows the page itself. Each takes the workspace the chat is in.
package struct ListedPages {
    /// How a page stands in a chat: room for its picture, the picture, the page at work in the picture's place, or
    /// nothing, when it can't be drawn.
    package enum Sight { case empty, still, live, missing }
    package let open: @MainActor (ArtifactItem, _ workspace: String?) -> Void
    package let menu: @MainActor (ArtifactItem, _ workspace: String?) -> NSMenu
    /// The page, as wide as there is room for. While it isn't at rest, as its agent works on it, no picture is made of
    /// it: the one from before stays.
    package let view: @MainActor (ArtifactItem, _ workspace: String?, _ rests: Bool, _ sight: Binding<Sight>) -> AnyView
    package init(
        open: @escaping @MainActor (ArtifactItem, _ workspace: String?) -> Void,
        menu: @escaping @MainActor (ArtifactItem, _ workspace: String?) -> NSMenu,
        view:
            @escaping @MainActor (
                ArtifactItem, _ workspace: String?, _ rests: Bool, _ sight: Binding<Sight>
            ) -> AnyView
    ) {
        self.open = open
        self.menu = menu
        self.view = view
    }
}
