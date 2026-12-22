import AppKit

/// A tab that can be shown in more than one way, and has the control that changes it at the right end of its strip
/// while it is the chosen tab.
@MainActor
package protocol SwitchingTab: TabContent {
    /// nil shows none.
    var control: TabControl? { get }
}

/// A tab's own control, whole and in the small form a narrow strip has room for.
package struct TabControl {
    package let wide: NSView, narrow: NSView
    package init(wide: NSView, narrow: NSView) {
        self.wide = wide
        self.narrow = narrow
    }
}
