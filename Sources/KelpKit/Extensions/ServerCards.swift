import AppKit
import Core
import SwiftUI

/// The sidebar's server cards, supplied by the built-in that knows SSH servers (Servers): the header over the projects
/// on one host, and what a remote project's hover card adds. Their menus come from the built-in's `rowMenu`. Without
/// server cards, a remote project is a row like any other.
package struct ServerCards {
    /// Makes the header's row. The sidebar brings it up to date as the server's rows and the card's look change.
    @_spi(Window) public let header: @MainActor (_ host: String, _ row: ServerRow) -> SidebarRow
    /// The part a remote project's hover card shows under its title; `close` puts the card away.
    @_spi(Window) public let section: @MainActor (_ host: String, _ close: @escaping () -> Void) -> AnyView
    /// Tells the built-in which hosts the sidebar lists, each time the sidebar builds its rows.
    @_spi(Window) public let listed: @MainActor (_ hosts: Set<String>) -> Void
    package init(
        header: @escaping @MainActor (String, ServerRow) -> SidebarRow,
        section: @escaping @MainActor (String, @escaping () -> Void) -> AnyView,
        listed: @escaping @MainActor (Set<String>) -> Void
    ) {
        self.header = header
        self.section = section
        self.listed = listed
    }
}

/// What a machine's header asks of the sidebar: whether the machine's projects are folded away, a way to fold or open
/// them, the chats a fold hides that have something going on (most pressing first), and the list's ink (its colour,
/// which the header takes in its steps, and its font), so the header reads as one of the list's rows.
package struct ServerRow {
    package let folded: @MainActor () -> Bool
    package let fold: @MainActor () -> Void
    package let held: @MainActor () -> [Session]
    package let ink: @MainActor () -> (color: NSColor, font: NSFont)
    @_spi(Window) public init(
        folded: @escaping @MainActor () -> Bool, fold: @escaping @MainActor () -> Void,
        held: @escaping @MainActor () -> [Session], ink: @escaping @MainActor () -> (color: NSColor, font: NSFont)
    ) {
        (self.folded, self.fold, self.held, self.ink) = (folded, fold, held, ink)
    }
}

/// A row a built-in makes for the sidebar (a server's header). `update` makes the row show the current state of what it
/// stands for.
@MainActor
package protocol SidebarRow: NSView {
    func update()
}
