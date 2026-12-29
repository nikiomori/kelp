import AppKit
import DesignKit
import KelpKit

/// A preview that has something to say in the bar under it.
@MainActor
protocol PreviewInBar: NSView {
    /// Puts what there is to know of the file after its kind, and what can be done with it at the bar's end.
    func fill(_ bar: EditorStatusBar)
    /// The view that takes the keys, so ⌘C and the arrows go to it.
    var keys: NSView { get }
}

extension PreviewInBar {
    var keys: NSView { self }
}

/// A preview shown larger or smaller: with ⌘+, ⌘− and ⌘0 while its tab is in front, and from its bar (`ZoomButton`).
@MainActor
protocol ZoomingPreview: NSView {
    /// How large the file is shown, 1 for its own size. Nil while that isn't known.
    var zoom: CGFloat? { get }
    /// Whether the file is as large as fits and stays so as the tab changes its size. Nil when there is nothing to fit.
    var isFitted: Bool? { get }
    func fit()
    func show(at zoom: CGFloat)
}

extension ZoomingPreview {
    /// One step larger (1) or smaller (-1), or the file's own size (nil), as the commands for the text's size go.
    func zoom(by step: Double?) {
        show(at: step.map { ZoomButton.next(after: zoom ?? 1, larger: $0 > 0) } ?? 1)
    }
}

/// How large a preview is shown, at the end of its bar: "62%". A click offers the other sizes.
@MainActor
final class ZoomButton {
    private static let steps: [CGFloat] = [0.05, 0.1, 0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4, 6, 8, 12, 16]

    let view: PointerButton
    private weak var preview: (any ZoomingPreview)?
    private let app: AppModel

    init(_ preview: any ZoomingPreview, app: AppModel) {
        self.app = app
        view = EditorStatusBar.button("", tip: String(localized: "Zoom")) {}
        self.preview = preview
        view.onClick = { [weak self] in self.map { $0.view.popUpMenuBelow($0.menu()) } }
        follow()
    }

    /// The size one step from `zoom`, which may lie between two of them (a fitted picture's does).
    static func next(after zoom: CGFloat, larger: Bool) -> CGFloat {
        (larger ? steps.first { $0 > zoom + 0.001 } : steps.last { $0 < zoom - 0.001 }) ?? zoom
    }

    /// Shows the size as it is now. The previews call it as they are zoomed and scrolled, so it changes only when that
    /// did.
    func follow() {
        let title = preview?.zoom.map { "\(Int(($0 * 100).rounded()))%" } ?? String(localized: "Fit")
        if view.title != title { view.title = title }
    }

    func menu() -> NSMenu {
        let menu = NSMenu(), preview = preview
        if let fitted = preview?.isFitted {
            menu.add(String(localized: "Fit")) { [weak preview] in preview?.fit() }.state = fitted ? .on : .off
        }
        /// Each is a command too, so it shows its key.
        func add(_ title: String, _ step: Double?, _ command: String) {
            let item = menu.add(title) { [weak preview] in preview?.zoom(by: step) }
            app.extensions.showKey(command, on: item)
        }
        add(String(localized: "Actual Size"), nil, "view.defaultTextSize")
        menu.addItem(.separator())
        add(String(localized: "Zoom In"), 1, "view.biggerText")
        add(String(localized: "Zoom Out"), -1, "view.smallerText")
        return menu
    }
}
