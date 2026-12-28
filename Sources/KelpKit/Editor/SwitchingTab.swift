import AppKit
import DesignKit

/// A tab that can be shown in more than one way, and has the control that changes it at the right end of its strip
/// while it is the chosen tab.
@MainActor
package protocol SwitchingTab: TabContent {
    /// The tab is a chat, and another pane is the one you're in: its controls stand in fainter ink, here and in its
    /// strip.
    var isOther: Bool { get set }
    var isChat: Bool { get }
    /// nil shows none.
    var control: TabControl? { get }
}

/// A tab's own control, whole and in the small form a narrow strip has room for.
package struct TabControl {
    package let wide: NSView, narrow: NSView
    /// A setting in the whole form that is its sign alone once the tabs' names need its words' room.
    package let setting: TextButton?
    package init(wide: NSView, narrow: NSView, setting: TextButton? = nil) {
        (self.wide, self.narrow, self.setting) = (wide, narrow, setting)
    }

    /// Shows the one that has room, and says whether that changed.
    @MainActor @discardableResult package func fit(small: Bool) -> Bool {
        guard wide.isHidden != small || narrow.isHidden == small else { return false }
        (wide.isHidden, narrow.isHidden) = (small, !small)
        return true
    }
}
