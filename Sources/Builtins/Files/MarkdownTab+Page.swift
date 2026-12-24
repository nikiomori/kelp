import AppKit
import Core
import DesignKit
import EditorKit
import KelpKit
import Markdown
import UniformTypeIdentifiers

/// A Markdown file written on the page it reads as: the editor shows the page itself (`CodeEditor.showsPage`), and the
/// preview stays for agents' pages and Kelp's help, which are read.
extension MarkdownTab {
    /// Whether the file is written on its page: Page and Markdown, not Edit, Split and Preview.
    /// Limit: a file longer than `CodeEditor.pageLimit` when it opens keeps the three, as a page that long is slow to
    /// type on.
    var canWriteOnPage: Bool {
        page == .markdown && !ArtifactBar.isPage(url.path) && !startInPreview && editor.isMarkdown
            && editor.text.utf16.count <= CodeEditor.pageLimit
    }

    /// Gives the editor's page what the app draws and opens for it.
    func setUpPage() {
        let folder = url.deletingLastPathComponent(), drawer = PageDrawer(folder: folder)
        editor.drawObjects = { [weak self] objects in
            guard let self else { return [:] }
            let dark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return await drawer.draw(objects, definitions: editor.definitions, dark: dark)
        }
        editor.onLink = { [weak self] in self?.openLink($0) }
        editor.savePicture = { [weak self] in await self?.savePicture($0) }
    }

    /// Saves a picture beside the file, and says how the page writes it. One that's under the file's folder already
    /// stays where it is.
    private func savePicture(_ image: PageImage) async -> (address: String, name: String)? {
        let failed = String(localized: "Couldn’t copy the picture."),
            folder = url.deletingLastPathComponent().path + "/"
        var name: String?
        switch image {
        case .file(let file) where file.path.hasPrefix(folder): name = String(file.path.dropFirst(folder.count))
        case .file(let file): name = await copyBeside(file, failed: failed)
        case .choose:
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.image]
            guard await runSheet(panel) == .OK, let picked = panel.url else { return nil }
            return await savePicture(.file(picked))
        case .data(let png):
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(await freePictureName())
            do { try png.write(to: file) } catch {
                Banner.show(error.localizedDescription, style: .error)
                return nil
            }
            name = await copyBeside(file, failed: failed)
        }
        return name.map(Self.written)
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
