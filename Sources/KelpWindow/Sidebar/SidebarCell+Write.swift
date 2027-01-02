// A chat's new state written into its name (`InkPen`), when a working chat stops to ask, fails, finishes with news, or
// answers while its work still runs.
import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit

extension SidebarCell {
    /// The name as it is, to write the new ink over (`writeIn`). Nil when there is nothing to write: the chat wasn't
    /// working, its new state earns no mark, the row isn't on screen, or Reduce Motion is on.
    func nameBeforeWriting(_ next: Session) -> InkPen.Old? {
        shimmering && (Self.corner(next) != nil || next.answeredAtWork) ? InkPen.old(title) : nil
    }

    /// Writes the name's new ink over `old`, which is at the working name's rest. A blue name's glint, where it is the
    /// name's mask, waits for the pen to be done with it.
    func writeIn(over old: InkPen.Old) {
        let pale = title.shimmerRest
        pen.write(title, over: old, in: self, ink: glints ? SidebarInk.answered : ink(.full), fade: pale) {
            [weak self] in
            if let self, self.glints { self.title.shimmer(true, glint: true) }
        }
    }
}
