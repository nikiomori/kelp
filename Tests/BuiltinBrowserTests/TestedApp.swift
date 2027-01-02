import AppKit
import Testing

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

/// The shell and the browser, and what stands for other features beside them: two panels and a file's tab, all empty.
@objc(TestedApp) private final class TestedApp: NSObject, TestedFeatures {
    static let builtins = [Builtins.workbench, Builtins.appearance, Builtins.browser, others]

    private static let others = Builtin("test.others", "Others", "Panels and files.", icon: "square") { _ in
        Contributions(
            panels: [("files", "Files"), ("git.changes", "Changes")].map { id, title in
                PanelSpec(id: id, title: title, icon: "square", extensionId: "test.others") {
                    let empty = NSViewController()
                    empty.view = NSView()
                    return empty
                }
            }, tabs: [TabProvider(schemes: ["file"], make: { FileStandIn($0) })])
    }
}

@MainActor private final class FileStandIn: TabContent {
    let view = NSView(), uri: String, title = "File", icon: NSImage? = nil
    init(_ uri: String) { self.uri = uri }
    func focus() {}
}

/// Tests that touch what the process has once (UserDefaults, the extensions folder, a menu bar): one at a time.
@Suite(.serialized) @MainActor struct OneAtATime {}
/// Tests whose views are handed an app of their own (each `AppRig` makes one): they run alongside the rest.
@MainActor struct AppOfItsOwn {}
