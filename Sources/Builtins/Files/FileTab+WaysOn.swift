import AppKit
import Core
import DesignKit
import KelpKit
import UniformTypeIdentifiers

/// What a file tab shows for a file Kelp can't: why, and the ways on from there, so no file is a dead end.
extension FileTab {
    /// Returns the view for a file the daemon refused to read, under the path every file has over it.
    func refused(_ why: Unopenable) -> NSView {
        // A disk image is nothing to read at any size, so its size isn't what keeps it from showing.
        let isImage = UTType(filenameExtension: url.pathExtension)?.conforms(to: .diskImage) == true
        let why = isImage && why != .special ? .binary : why
        let said = Self.message(
            Self.reason(why),
            detail: why == .binary ? String(localized: "It isn’t text, and macOS has no preview for it.") : nil,
            buttons: why == .special ? [] : waysOn)
        return inPage ? said : stacked(Self.crumbs(of: path, in: root, app: app), said)
    }

    /// Another app and the Finder. A file that would run as a program is only shown in the Finder, and one on a host,
    /// which no Finder shows, is downloaded, as on its server's page.
    private var waysOn: [NSButton] {
        if let (_, remote, there) = RemoteHost.containing(path) {
            return [
                ClosureButton(title: String(localized: "Download")) { [app] in
                    HostCopy.download(there, from: remote.host, in: app)
                }
            ]
        }
        let finder = ClosureButton(title: String(localized: "Show in Finder")) { [url] in
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        return WorkspaceActions.runs(url) ? [finder] : [OtherAppButton(path), finder]
    }
}

/// "Open in Another App…": the file's own app and Other…, or the choice of an app at once when it has none.
final class OtherAppButton: NSButton {
    private let path: String

    init(_ path: String) {
        self.path = path
        super.init(frame: .zero)
        title = String(localized: "Open in Another App…")
        target = self
        action = #selector(offer)
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    @objc private func offer() {
        guard let own = WorkspaceActions.ownApp(of: path) else { return choose() }
        let menu = NSMenu()
        WorkspaceActions.addOwnApp(own, for: path, to: menu)
        menu.addItem(.separator())
        menu.add(String(localized: "Other…")) { [weak self] in self?.choose() }
        popUpMenuBelow(menu)
    }

    private func choose() {
        let panel = NSOpenPanel(), path = path
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        Task {
            guard await runSheet(panel) == .OK, let app = panel.url else { return }
            WorkspaceActions.open(path, with: app)
        }
    }
}
