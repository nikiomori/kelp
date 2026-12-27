// Where a page stands in its tab, so WebKit's inspector fits beside it.
import AppKit
import WebKit

/// Holds a page. WebKit docks its inspector next to the view it is told of here, and sizes that one by hand to make
/// room: Auto Layout would stretch the page itself back over the inspector. That view is empty and the page's stage
/// follows it: WebKit keeps hold of it, so one with the page in it would never let the page go.
/// Limit: the way to name the view isn't public. Without it the docked inspector is behind the page.
@MainActor
final class PageStage: NSView {
    init(for web: WKWebView, in body: NSView) {
        super.init(frame: .zero)
        let room = NSView()
        room.autoresizingMask = [.width, .height]
        for part in [room, self] { body.addSubview(part) }
        translatesAutoresizingMaskIntoConstraints = false
        clipsToBounds = true   // a page with a size of its own isn't cut by its frame, and would lie over the inspector
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: room.topAnchor), bottomAnchor.constraint(equalTo: room.bottomAnchor),
            leadingAnchor.constraint(equalTo: room.leadingAnchor),
            trailingAnchor.constraint(equalTo: room.trailingAnchor)
        ])
        web.isInspectable = true
        web.translatesAutoresizingMaskIntoConstraints = false
        addSubview(web)
        let name = Selector(("_setInspectorAttachmentView:"))
        if web.responds(to: name) { web.perform(name, with: room) }
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }
}

extension BrowserTab {
    /// WebKit's own window for looking into a page, which "Inspect Element" opens. Limit: it isn't public. Without it
    /// that is the only way in.
    var inspector: NSObject? {
        let name = Selector(("_inspector"))
        guard web.responds(to: name), let found = web.perform(name)?.takeUnretainedValue() as? NSObject else {
            return nil
        }
        return ["show", "close", "isVisible"].allSatisfy { found.responds(to: Selector(($0))) } ? found : nil
    }
    var inspectorShows: Bool { inspector?.value(forKey: "isVisible") as? Bool == true }
    func toggleInspector() {
        inspector?.perform(Selector((inspectorShows ? "close" : "show")))
    }
}
