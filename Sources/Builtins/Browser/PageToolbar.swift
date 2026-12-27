// The toolbar of a page in a pane. While the page shows in the pages' half, its parts are in the row over it instead
// (`PlaceBar.row`).
import AppKit
import DesignKit

@MainActor
final class PageToolbar {
    /// What the bar is made of, in its order. `paneOnly` stays out of the row in the pages' half.
    struct Parts { let leading: [NSView], address: AddressField, tools: [NSView], paneOnly: [NSView] }

    let slot = NSView()
    private let bar = Bar.content([])
    private var parts: Parts?
    private lazy var shut = slot.heightAnchor.constraint(equalToConstant: 0)

    func make(_ parts: Parts) -> NSView {
        self.parts = parts
        slot.pinBottom(bar)
        slot.heightAnchor.constraint(equalTo: bar.heightAnchor).withPriority(999).isActive = true
        takeBack()
        return slot
    }
    /// Its parts for the row over the page, which leaves no bar here.
    func lend() -> Parts? {
        shut.isActive = true
        parts?.address.isPlain = true
        return parts
    }
    func takeBack() {
        guard let parts else { return }
        shut.isActive = false
        parts.address.isPlain = false
        bar.set(parts.leading + [parts.address], parts.tools, stretching: parts.address)
    }
}
