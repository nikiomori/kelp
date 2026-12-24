import AppKit
import Core
import EditorKit
import KelpKit
import Markdown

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
