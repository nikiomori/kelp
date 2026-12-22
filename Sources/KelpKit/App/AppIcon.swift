import AppKit
import Core

/// The icons Kelp can have in the Dock (Settings › Appearance). Black is the app's own icon, which macOS draws itself,
/// in the icon style of System Settings; the others are pictures.
/// Limit: a picture looks the same in every icon style, because macOS gives an app no other way to change its icon.
enum AppIcon: String, CaseIterable {
    case black, braces, forest, blueprint

    /// The icon in the app itself (Resources/AppIcon.icon), so also what Finder and notifications show.
    static let own = AppIcon.black

    var name: String {
        switch self {
        case .braces: String(localized: "Braces")
        case .forest: String(localized: "Forest")
        case .blueprint: String(localized: "Blueprint")
        case .black: String(localized: "Black", comment: "An app icon")
        }
    }

    var picture: NSImage? {
        Bundle.module.url(forResource: rawValue, withExtension: "png", subdirectory: "AppIcons")
            .flatMap(NSImage.init(contentsOf:))
    }

    /// Kelp Beta and Kelp Dev keep the icon that tells them from Kelp, though their settings start as a copy of its.
    static let canChoose = Bundle.main.object(forInfoDictionaryKey: "KelpHome") == nil

    /// The last choice, kept in the app's defaults too: it is there at launch, before the settings arrive from kelpd,
    /// and the Dock's plug-in reads it while Kelp is closed (`KelpDockTile`, which has the same key).
    static let key = "appIcon"
    static func last(in defaults: UserDefaults = .standard) -> AppIcon {
        defaults.string(forKey: key).flatMap(AppIcon.init) ?? own
    }
    func keep(in defaults: UserDefaults = .standard) { defaults.set(rawValue, forKey: Self.key) }

    /// What `NSApp.applicationIconImage` is set to: nil gives the app its own icon back.
    var dockImage: NSImage? { self == Self.own ? nil : picture }
}
