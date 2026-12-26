import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import UniformTypeIdentifiers
import os

/// One picture the agent looked at: the step that showed it, and which of the step's it is.
struct ChatPicture: Hashable {
    var step: String, index: Int

    static func all(_ steps: [SessionConversation.Step]?) -> [ChatPicture] {
        (steps ?? []).flatMap { step in
            step.id.map { id in (0..<(step.pictures ?? 0)).map { ChatPicture(step: id, index: $0) } } ?? []
        }
    }
}

/// The pictures a run of tools looked at, small, in a row; a click shows them full size in Quick Look.
struct ChatPictures: View {
    let pictures: [ChatPicture], model: ChatModel
    @State private var all = false
    static let shown = 4
    /// Four of them and the count of the rest stand in one row of the column, smaller in a narrower pane.
    static let width = (ChatView.column - CGFloat(shown) * Metrics.gapWide) / CGFloat(shown + 1)
    static let shape: CGFloat = 5 / 3

    var body: some View {
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(minimum: 0, maximum: Self.width), spacing: Metrics.gapWide),
                count: Self.shown + 1),
            alignment: .leading, spacing: Metrics.gapWide
        ) {
            ForEach(all ? pictures : Array(pictures.prefix(Self.shown)), id: \.self) { picture in
                ChatPictureTile(picture: picture, model: model) {
                    Task { await model.lookAt(pictures, from: picture) }
                }
            }
            if !all, pictures.count > Self.shown {
                Button {
                    model.holds = true
                    all = true
                } label: {
                    Text(verbatim: "+\(pictures.count - Self.shown)").font(.ui(TextSize.body))
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .aspectRatio(Self.shape, contentMode: .fit)
                        .background(
                            Color(nsColor: .fillRest),
                            in: RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous))
                }
                .buttonStyle(PointerButtonStyle(flush: true))
                .accessibilityLabel(String(localized: "Show All"))
            }
        }
    }
}

private struct ChatPictureTile: View {
    let picture: ChatPicture, model: ChatModel, open: () -> Void
    @State private var image: NSImage?
    @State private var missing = false

    var body: some View {
        Button(action: open) {
            Color(nsColor: .fillRest).overlay {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                } else if missing {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .aspectRatio(ChatPictures.shape, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor))
            }
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        .disabled(missing)
        .accessibilityLabel(String(localized: "Picture"))
        .task(id: picture) {
            image = await model.thumbnail(picture)
            missing = image == nil && !Task.isCancelled
        }
    }
}

extension ChatModel {
    private func bytes(_ picture: ChatPicture) async -> Data? {
        (await app.quiet(SessionStepResult(id: id, step: picture.step, picture: picture.index)) ?? nil)?.picture
    }

    /// A small copy of a picture, kept while the chat is shown.
    func thumbnail(_ picture: ChatPicture) async -> NSImage? {
        if let kept = thumbnails[picture] { return kept }
        guard let data = await bytes(picture) else { return nil }
        let small = await Task.detached { () -> CGImage? in
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 400
            ]
            return CGImageSourceCreateWithData(data as CFData, nil).flatMap {
                CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary)
            }
        }.value
        let image = small.map { NSImage(cgImage: $0, size: .zero) }
        thumbnails[picture] = image
        return image
    }

    /// Shows a run's pictures full size; the arrow keys go through them.
    func lookAt(_ pictures: [ChatPicture], from first: ChatPicture) async {
        await Self.look(
            through: pictures, from: first,
            file: { [self] picture in
                guard let data = await bytes(picture) else { return nil }
                return await Self.write(data, picture, chat: id)
            },
            show: {
                PathQuickLook.show($0, at: $1)
                return PathQuickLook.looks
            }, came: { PathQuickLook.came($0, at: $1, of: $2) })
    }

    /// Shows `first` as soon as it is read. The others come for as long as someone looks: the nearest first, and the
    /// next one before the last one.
    static func look(
        through pictures: [ChatPicture], from first: ChatPicture, file: (ChatPicture) async -> URL?,
        show: ([URL?], Int) -> Int, came: (URL, Int, Int) -> Bool
    ) async {
        guard let start = pictures.firstIndex(of: first), let shown = await file(first) else { return NSSound.beep() }
        let look = show(pictures.map { $0 == first ? shown : nil }, start)
        let far = { (index: Int) in index > start ? 2 * (index - start) - 1 : 2 * (start - index) }
        for index in pictures.indices.sorted(by: { far($0) < far($1) }).dropFirst() {
            if let next = await file(pictures[index]), !came(next, index, look) { return }
        }
    }

    /// Quick Look shows files, so a picture goes to one in the temporary folder, which macOS empties.
    nonisolated static func write(_ data: Data, _ picture: ChatPicture, chat: String) async -> URL? {
        await Task.detached { () -> URL? in
            let type = CGImageSourceCreateWithData(data as CFData, nil).flatMap(CGImageSourceGetType)
            guard let kind = type.flatMap({ UTType($0 as String) })?.preferredFilenameExtension else { return nil }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kelp-chat-" + chat)
            let name = picture.step.filter { $0.isLetter || $0.isNumber } + "-\(picture.index + 1)." + kind
            let file = folder.appendingPathComponent(name)
            return Logger.kelp("chat").attempt("writing a chat's picture") {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: file)
                return file
            }
        }.value
    }
}
