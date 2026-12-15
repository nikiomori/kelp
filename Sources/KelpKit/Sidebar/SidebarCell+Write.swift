// A chat's new state written into its name (`InkPen`), when a working chat stops to ask, fails, or finishes with news.
import AppKit
import Core
import DesignKit

extension SidebarCell {
    /// The name as it is, to write the new ink over (`writeIn`). Nil when there is nothing to write: the chat wasn't
    /// working, its new state earns no mark, the row isn't on screen, or Reduce Motion is on.
    func nameBeforeWriting(_ next: Session) -> InkPen.Old? {
        shimmering && Self.corner(next) != nil ? InkPen.old(title) : nil
    }

    /// Writes the name's new ink over `old`, which is at the working name's rest.
    func writeIn(over old: InkPen.Old) {
        pen.write(title, over: old, in: self, ink: ink(.full), fade: InkShade.shimmer.rawValue)
    }
}
