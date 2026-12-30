import AppKit
import Core
import UniformTypeIdentifiers

/// The icon beside a file or folder name (in Files, Source Control, tabs, Quick Open), from the theme picked in
/// Settings › Appearance. The themes are Plain, Colorful, System (Finder's icons), or a VS Code icon theme that an
/// extension adds. Plain, the default, is one grey page for every file, as the sidebar's open files have, because
/// colour in Kelp says a state and the name's extension already says the language. Colorful tints symbols by kind.
@MainActor
package struct FileIcon {
    let app: AppModel
    static let system = "default", colorful = "kelp.colorful", plain = "kelp.plain"
    /// What an unset `workbench.iconTheme` means.
    static let standard = plain

    /// The choices for `workbench.iconTheme`.
    var themes: [(id: String, label: String)] {
        [(Self.plain, "Plain"), (Self.colorful, "Colorful"), (Self.system, "System")]
            + app.extensions.all.iconThemes.map { ($0.id, $0.label) }
    }

    /// A value that changes with the pick and with installed extensions. Views showing icons reload when it changes.
    package var revision: String {
        "\(app.settings[SettingKeys.iconTheme])#\(app.extensions.revision)"
    }

    package func image(_ name: String, folder: Bool = false, expanded: Bool = false) -> NSImage {
        switch app.settings[SettingKeys.iconTheme] {
        case Self.plain: folder ? Self.plainFolder : Self.plainFile
        case Self.system: Self.systemIcon(name, folder: folder)
        case Self.colorful: ColorfulIcons.image(name, folder: folder)
        case let id:
            contributed(id)?.image(name, folder: folder, expanded: expanded) ?? Self.systemIcon(name, folder: folder)
        }
    }

    /// A page for a file, a folder for a folder, in grey whatever the view tints. Each is one image, as
    /// `NSImage.symbol` keeps its own: a fresh one made a file's tab look changed at every agent's step.
    private static let plainFile = grey("doc"), plainFolder = grey("folder")
    private static func grey(_ symbol: String) -> NSImage {
        let image = NSImage.symbol(symbol)
        return image.withSymbolConfiguration(.init(paletteColors: [.secondaryLabelColor])) ?? image
    }

    private static var systemIcons: [String: NSImage] = [:]
    private static func systemIcon(_ name: String, folder: Bool) -> NSImage {
        if folder { return .symbol("folder") }
        let ext = (name as NSString).pathExtension.lowercased()
        if let icon = systemIcons[ext] { return icon }
        let icon = NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data).resized(16)
        systemIcons[ext] = icon
        return icon
    }

    private static var loaded: (key: String, theme: IconTheme?)?
    private func contributed(_ id: String) -> IconTheme? {
        let key = "\(id)#\(app.extensions.revision)"
        if Self.loaded?.key != key {
            var theme: IconTheme?
            if let spec = app.extensions.all.iconThemes.first(where: { $0.id == id }) {
                do { theme = try IconTheme(contentsOf: spec.file) } catch {
                    Banner.show(
                        String(localized: "File icon theme “\(spec.label)”: \(error.localizedDescription)"),
                        style: .error)
                }
            }
            Self.loaded = (key, theme)
        }
        return Self.loaded?.theme
    }
}
