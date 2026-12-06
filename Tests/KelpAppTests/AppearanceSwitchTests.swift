import AppKit
import Core
import Testing

@testable import KelpApp
@testable import KelpKit

/// Switch to Dark (or Light) Appearance is in ⌘P while the theme is Match System, with a line saying what it does in
/// place of its menu. It flips Kelp alone: the setting stays Match System, the command then goes the other way, and
/// running it again follows macOS once more.
@MainActor @Test(arguments: [("auto", true), ("ghostty", false), ("kelp.dark", false)])
func switchingTheAppearanceFlipsKelpUntilSwitchedBack(theme: String, offered: Bool) throws {
    _ = testHome
    _ = NSApplication.shared
    let menu = NSApp.mainMenu, appearance = NSApp.appearance
    defer { (NSApp.mainMenu, NSApp.appearance) = (menu, appearance) }
    NSApp.appearance = nil
    let delegate = AppDelegate(builtins: Builtins.all), app = delegate.app
    app.extensions.reload()
    app.settings.apply([SettingKeys.theme.key: .string(theme)])
    delegate.buildMenu()   // the palette's commands are the menu bar's
    let palette = QuickOpen(app: app)
    palette.commandsOnly = true
    func row() -> QuickOpen.Item? {
        palette.collect()
        return palette.all.first { $0.title.hasPrefix("Switch to ") }
    }
    guard offered else { return #expect(row() == nil) }
    let system = app.themes.isDark
    for dark in [!system, system] {
        let switching = try #require(row())
        #expect(switching.title == (dark ? "Switch to Dark Appearance" : "Switch to Light Appearance"))
        #expect(switching.detail == "Until you switch back; Match System stays chosen")
        #expect(switching.icon == "circle.lefthalf.filled")
        switching.action()
        #expect(app.themes.isDark == dark && app.settings[SettingKeys.theme] == "auto")
    }
    #expect(NSApp.appearance == nil)   // switched back: macOS's own look again
}
