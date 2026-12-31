import AppKit
import Core
import DesignKit
import EditorKit
import KelpKit
import UniformTypeIdentifiers

/// What the app does for a page that's written on.
extension PageTools {
    /// Gives the editor's page what the app draws, opens and keeps for it.
    func setUpPage() {
        editor.drawObjects = { [weak self] objects in
            guard let self else { return [:] }
            let dark = editor.view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return await drawer.draw(
                objects, definitions: editor.definitions, text: editor.pageText, dark: dark)
        }
        editor.onLink = { [weak self] in self?.openLink($0) }
        editor.savePicture = { [weak self] in await self?.savePicture($0) }
    }

    /// Saves a picture with the text, and says how the page writes it. One that's under the file's folder already
    /// stays where it is.
    private func savePicture(_ image: PageImage) async -> (address: String, name: String)? {
        let folder = url.deletingLastPathComponent().path + "/"
        var path: String?
        switch image {
        case .file(let file) where file.path.hasPrefix(folder): path = String(file.path.dropFirst(folder.count))
        case .file(let file): path = await keep(file)
        case .choose:
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.image]
            guard await runSheet(panel) == .OK, let picked = panel.url else { return nil }
            return await savePicture(.file(picked))
        case .data(let png):
            let name = if let pictureName { pictureName + ".png" } else { await freePictureName() }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            do { try png.write(to: file) } catch {
                Banner.show(error.localizedDescription, style: .error)
                return nil
            }
            path = await keep(file)
        }
        return path.map(Self.written)
    }

    /// The file's own name with the first number no picture beside it has: launch-plan-1.png.
    private func freePictureName() async -> String {
        let name = url.deletingPathExtension().lastPathComponent, folder = url.deletingLastPathComponent()
        var number = 1
        while true {
            let picture = "\(name)-\(number).png"
            guard await app.quiet(FilesStat(path: folder.appendingPathComponent(picture).path)) != nil else {
                return picture
            }
            number += 1
        }
    }

    /// A picture's path as an address in Markdown, and its name for the words that stand for it.
    static func written(_ path: String) -> (address: String, name: String) {
        let plain = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "()"))
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return (path.addingPercentEncoding(withAllowedCharacters: plain) ?? path, name.filter { !"[]\\".contains($0) })
    }

    /// Opens a link clicked on the page: a heading of its own, or what the preview's links open.
    private func openLink(_ address: String) {
        if address.hasPrefix("#") {
            let name = String(address.dropFirst())
            if !editor.goTo(heading: name.removingPercentEncoding ?? name) { NSSound.beep() }
            return
        }
        guard let link = URL(string: address, relativeTo: url)?.absoluteURL else { return NSSound.beep() }
        PreviewLinks.open(link, in: app)
    }
}
