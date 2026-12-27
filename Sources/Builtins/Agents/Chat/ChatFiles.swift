import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import UniformTypeIdentifiers
import WorkbenchKit

/// The files that go with the message, as small tiles over its words: a picture as itself, another file by its name.
struct ChatFiles: View {
    @Bindable var model: ChatModel

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Metrics.gapWide) {
                ForEach(model.draft.files, id: \.self) { path in
                    ChatFileTile(path: path) { model.draft.files.removeAll { $0 == path } }
                }
            }
        }
        .scrollIndicators(.never)
    }
}

private struct ChatFileTile: View {
    let path: String, remove: () -> Void
    @State private var picture: NSImage?
    private var name: String { (path as NSString).lastPathComponent }

    var body: some View {
        HStack(spacing: Metrics.gap) {
            if let picture {
                Image(nsImage: picture).resizable().scaledToFill()
                    .frame(width: Metrics.rowMenu * 1.4, height: Metrics.rowMenu).clipped()
            } else {
                Image(systemName: "doc").foregroundStyle(.secondary)
                Text(verbatim: name).lineLimit(1).truncationMode(.middle).frame(maxWidth: Metrics.settingField)
            }
            Button(action: remove) { Image(systemName: "xmark") }
                .buttonStyle(IconButtonStyle(String(localized: "Remove \(name)")))
        }
        .font(.ui(TextSize.row))
        .padding(.leading, picture == nil ? Metrics.gapWide : 0).padding(.trailing, Metrics.gapTight)
        .frame(height: Metrics.rowMenu)
        .background(Color(nsColor: .fillRest))
        .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous))
        .help(name)
        .task(id: path) { picture = await Self.thumbnail(path) }
    }

    /// A small copy of a picture, made off the main thread. nil for any other file.
    private nonisolated static func thumbnail(_ path: String) async -> NSImage? {
        let type = UTType(filenameExtension: (path as NSString).pathExtension)
        guard type?.conforms(to: .image) == true else { return nil }
        let small = await Task.detached { () -> CGImage? in
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 160,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            return CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil).flatMap {
                CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary)
            }
        }.value
        return small.map { NSImage(cgImage: $0, size: .zero) }
    }
}

// MARK: Opening

extension ChatModel {
    /// Opens a link of the agent's as its terminal does.
    func open(_ url: URL) {
        guard let session else { return }
        if url.isFileURL, let line = url.fragment, line.hasPrefix("L"), let workspace = session.worktreeId {
            let file = TabURI.file(url.path(percentEncoded: false), line: Int(line.dropFirst()))
            _ = app.workbench.openBeside(file, in: workspace)
            return
        }
        PaneView.openLink(
            url, cwd: session.currentDir, elsewhere: app.repos.map(\.path), workspace: session.worktreeId,
            session: id, in: app)
    }

    func fullPath(_ path: String) -> String {
        path.hasPrefix("/") ? path : ((session?.currentDir ?? "/") as NSString).appendingPathComponent(path)
    }

    /// The folder a file is in, from the chat's own ("" for a file right in it).
    func folder(of path: String) -> String {
        let folder = (fullPath(path) as NSString).deletingLastPathComponent
        guard let session, folder != session.cwd else { return "" }
        return Paths.relative(folder, to: session.cwd) ?? (folder as NSString).abbreviatingWithTildeInPath
    }
}
