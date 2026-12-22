import AppKit

/// Keeps the icon chosen in Settings › Appearance in the Dock while Kelp is closed. The Dock loads this from
/// Kelp.app/Contents/PlugIns (NSDockTilePlugIn in Info.plist), in a process of its own, so it links nothing of Kelp's.
/// While Kelp runs, the app draws its icon itself (`DockIcon`).
@objc(KelpDockTilePlugIn) public final class DockTilePlugIn: NSObject, NSDockTilePlugIn {
    private var tile: NSDockTile?

    public func setDockTile(_ dockTile: NSDockTile?) {
        tile = dockTile
        guard let tile else { return }
        // …/Kelp.app/Contents/PlugIns/KelpDockTile.plugin
        let app = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let id = Bundle(url: app)?.bundleIdentifier ?? ""
        CFPreferencesAppSynchronize(id as CFString)
        let choice = CFPreferencesCopyAppValue("appIcon" as CFString, id as CFString) as? String
        tile.contentView = Self.picture(choice, in: app).map { NSImageView(image: $0) }
        tile.display()
    }

    /// The chosen icon's picture in the app, or nil for the app's own icon, which the Dock draws by itself.
    static func picture(_ choice: String?, in app: URL) -> NSImage? {
        guard let choice, choice != "braces" else { return nil }
        let resources = Bundle(url: app.appendingPathComponent("Contents/Resources/Kelp_KelpKit.bundle"))
        return resources?.url(forResource: choice, withExtension: "png", subdirectory: "AppIcons")
            .flatMap(NSImage.init(contentsOf:))
    }
}
