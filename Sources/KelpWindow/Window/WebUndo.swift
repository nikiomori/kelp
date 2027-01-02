@_spi(Window) import KelpKit
import WebKit

/// Each page has steps of its own for ⌘Z. WebKit leaves them with the page's window: there ⌘Z in another field changed
/// a page out of sight, and nothing keeps what a step is for once its page is gone, which can end the app. This holds
/// for every web view, as WebKit itself makes the one in an extension's window.
extension WKWebView {
    private static var stepsKey: UInt8 = 0
    private var steps: UndoManager {
        if let kept = objc_getAssociatedObject(self, &Self.stepsKey) as? UndoManager { return kept }
        let new = UndoManager()
        objc_setAssociatedObject(self, &Self.stepsKey, new, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return new
    }
    override open var undoManager: UndoManager? { steps }

    // The menu's Undo and Redo, which the window would answer with its own steps.
    @objc func undo(_ sender: Any?) { steps.undo() }
    @objc func redo(_ sender: Any?) { steps.redo() }
    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)):
            item.title = steps.undoMenuItemTitle
            return steps.canUndo
        case #selector(redo(_:)):
            item.title = steps.redoMenuItemTitle
            return steps.canRedo
        default: return validateUserInterfaceItem(item)
        }
    }
}
