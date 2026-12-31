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
    /// The name of the file it was read from.
    var name: String?
    /// The file itself, for one of a message that the agent has no picture of on record.
    var file: String?

    static func all(_ steps: [SessionConversation.Step]?) -> [ChatPicture] {
        (steps ?? []).flatMap { step -> [ChatPicture] in
            guard let id = step.id else { return [] }
            return (0..<(step.pictures ?? 0)).map { ChatPicture(step: id, index: $0, name: name(step.detail)) }
        }
    }

    private static func name(_ path: String) -> String? {
        let file = (path as NSString).lastPathComponent as NSString
        return FilePreviews.pictures.contains(file.pathExtension.lowercased()) ? file.deletingPathExtension : nil
    }

    /// A message's pictures and its words. The agent has the pictures on record with the message, and marks for them in
    /// the words. Until it has the message, and with one told only their paths, they are the files it begins with. So
    /// they are when there are more of those: the agent took only so many pictures (`PictureLimits.count`).
    static func split(_ message: String, _ recorded: [ChatPicture] = []) -> (pictures: [ChatPicture], words: String) {
        let sent = Self.sent(message, recorded)
        guard sent.files.count > recorded.count else { return (recorded, sent.words) }
        return (sent.files.map { ChatPicture(step: $0, index: 0, name: name($0), file: $0) }, sent.words)
    }
    /// A message without the marks, and the pictures whose files it names.
    static func sent(_ message: String, _ recorded: [ChatPicture]) -> SentPictures {
        let marked = recorded.isEmpty ? nil : message.prefixMatch(of: marks.regex)?.range.upperBound
        return SentPictures(marked.map { message[$0...].trimmingCharacters(in: .whitespacesAndNewlines) } ?? message)
    }
    /// "[Image #1]" of Claude Code, Codex and Grok, "[Image 1]" of OpenCode and Kilo, "[image: Queue.png]" of Copilot.
    /// One among the words is a part of the sentence.
    private static let marks = HeldRegex(/\s*(?:\[(?:Image #?\d+|image: [^\]\n]+)\]\s*)*/)

    /// How large a picture is drawn, whole: all of one height in a row, larger alone, and none larger than it is.
    static func size(_ picture: CGSize, alone: Bool) -> CGSize {
        let scale = min(1, (alone ? Metrics.chatPicture : Metrics.chatPictureRow) / max(picture.height, 1))
        return CGSize(width: picture.width * scale, height: picture.height * scale)
    }
}

/// The pictures a run of tools looked at, or a message came with. A click shows them full size in Quick Look.
struct ChatPictures: View {
    let pictures: [ChatPicture], model: ChatModel
    @State private var all = false
    static let shown = 4

    var body: some View {
        PictureRows {
            ForEach(all ? pictures : Array(pictures.prefix(Self.shown)), id: \.self) { picture in
                ChatPictureTile(picture: picture, alone: pictures.count == 1, model: model) {
                    Task { await model.lookAt(pictures, from: picture) }
                }
            }
            if !all, pictures.count > Self.shown {
                Button {
                    model.holds = true
                    all = true
                } label: {
                    Text(verbatim: "+\(pictures.count - Self.shown)").font(.chat(TextSize.body))
                        .foregroundStyle(.secondary)
                        .frame(width: Metrics.chatPictureRow / 2, height: Metrics.chatPictureRow)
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

/// Pictures side by side, each as wide as it is, going on in the next row. One wider than the column is made smaller.
struct PictureRows: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(proposal.width ?? .infinity, subviews)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(bounds.width, subviews)) {
            let at = CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY)
            view.place(at: at, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(_ width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        Self.frames(
            subviews.map {
                let ideal = $0.sizeThatFits(.unspecified)
                return ideal.width <= width ? ideal : $0.sizeThatFits(ProposedViewSize(width: width, height: nil))
            }, in: width)
    }

    static func frames(_ sizes: [CGSize], in width: CGFloat) -> [CGRect] {
        var at = CGPoint.zero, bottom: CGFloat = 0
        return sizes.map { size in
            if at.x > 0, at.x + size.width > width { at = CGPoint(x: 0, y: bottom + Metrics.gapWide) }
            defer { at.x += size.width + Metrics.gapWide }
            bottom = max(bottom, at.y + size.height)
            return CGRect(origin: at, size: size)
        }
    }
}

private struct ChatPictureTile: View {
    let picture: ChatPicture, alone: Bool, model: ChatModel, open: () -> Void
    @State private var image: NSImage?
    @State private var missing = false

    var body: some View {
        let shows = picture.name ?? String(localized: "Picture")
        Group {
            if let image = image ?? model.thumbnails[picture]?.image {
                PictureFace(image: image, shows: shows, alone: alone, open: open) { await model.file(picture) }
            } else {
                RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous).fill(Color(nsColor: .fillRest))
                    .overlay { if missing { Image(systemName: "photo").foregroundStyle(.secondary) } }
                    .frame(width: Metrics.chatPictureRow, height: Metrics.chatPictureRow)
                    .help(shows).accessibilityLabel(shows)
            }
        }
        .task(id: [picture.step, "\(picture.index)", "\(alone)"]) {
            let read = await model.thumbnail(picture, alone: alone)
            guard !Task.isCancelled else { return }
            image = read ?? image
            missing = image == nil
        }
    }
}

/// A picture in the chat. A click opens it, a right-click copies or saves it, and it can be dragged out.
struct PictureFace: View {
    let image: NSImage, shows: String, alone: Bool, open: () -> Void
    /// The whole picture as a file, once it is there.
    let file: () async -> URL?
    /// The file, read as the pointer comes: a drag has to have it when it begins.
    @State private var ready: URL?

    var body: some View {
        let size = ChatPicture.size(image.size, alone: alone)
        Image(nsImage: image).resizable().scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor))
            }
            // No ideal height, and none of what a short chat has to give: in a column narrower than the picture it
            // would stay, with empty room over and under it.
            .frame(idealWidth: size.width, maxWidth: size.width, maxHeight: size.height)
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside, ready == nil { Task { ready = await file() } }
            }
            .onDrag { ready.flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() }
            .onTapGesture(perform: open)
            .contextMenu { PictureMenu(file: file) }
            .help(shows).accessibilityLabel(shows)
            .accessibilityAddTraits(.isButton).accessibilityAction(.default, open)
    }
}

/// What a right click on a picture offers.
struct PictureMenu: View {
    /// The whole picture as a file, once it is there.
    let file: () async -> URL?

    var body: some View {
        Button(String(localized: "Copy Picture")) { with { await Self.copy($0) } }
        Button(String(localized: "Save As…")) { with { await Self.save($0) } }
        Button(String(localized: "Open in Preview")) { with { Self.preview($0) } }
    }

    private func with(_ act: @escaping @MainActor (URL) async -> Void) {
        Task {
            guard let file = await file() else { return NSSound.beep() }
            await act(file)
        }
    }

    private static func copy(_ file: URL) async {
        let bytes = await Task.detached {
            Logger.kelp("chat").attempt("reading a picture to copy") { try Data(contentsOf: file) }
        }.value
        guard let bytes, let image = NSImage(data: bytes) else { return NSSound.beep() }
        copyPicture(image, bytes: bytes, type: UTType(filenameExtension: file.pathExtension))
    }

    private static func save(_ file: URL) async {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.lastPathComponent
        panel.allowedContentTypes = UTType(filenameExtension: file.pathExtension).map { [$0] } ?? []
        guard await runSheet(panel) == .OK, let to = panel.url else { return }
        do {
            // The panel asked before one there is replaced.
            try await Task.detached { try Data(contentsOf: file).write(to: to, options: .atomic) }.value
        } catch {
            Banner.show(String(localized: "Couldn’t save the picture: \(error.localizedDescription)"), style: .error)
        }
    }

    private static func preview(_ file: URL) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") else {
            return NSSound.beep()
        }
        NSWorkspace.shared.open([file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}

extension ChatModel {
    private func bytes(_ picture: ChatPicture) async -> Data? {
        if let file = picture.file.map(URL.init(fileURLWithPath:)) {
            return await Task.detached {
                Logger.kelp("chat").attempt("reading a picture sent") { try Data(contentsOf: file) }
            }.value
        }
        return (await app.quiet(SessionStepResult(id: id, step: picture.step, picture: picture.index)) ?? nil)?.picture
    }

    /// A copy of a picture, sharp at the size it is drawn (`ChatPicture.size`), kept while the chat is shown.
    func thumbnail(_ picture: ChatPicture, alone: Bool) async -> NSImage? {
        if let kept = thumbnails[picture], kept.alone || !alone { return kept.image }
        guard let data = await bytes(picture) else { return nil }
        guard let image = await Task.detached(operation: { Self.small(data, alone: alone) }).value else { return nil }
        thumbnails[picture] = (image, alone)
        return image
    }

    /// Twice as many pixels as points, and the size of the whole picture, a point for each of its pixels.
    nonisolated static func small(_ data: Data, alone: Bool) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = facts[kCGImagePropertyPixelWidth] as? CGFloat,
            let height = facts[kCGImagePropertyPixelHeight] as? CGFloat
        else { return nil }
        // A photo that lies on its side stands up in the copy.
        let turned = (facts[kCGImagePropertyOrientation] as? Int ?? 1) > 4
        let whole = turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        let drawn = ChatPicture.size(whole, alone: alone)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(2 * max(drawn.width, drawn.height), 1600)
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map {
            NSImage(cgImage: $0, size: whole)
        }
    }

    /// A picture as a file of its own.
    func file(_ picture: ChatPicture) async -> URL? {
        guard let data = await bytes(picture) else { return nil }
        return await Self.write(data, picture, chat: id)
    }

    /// Shows a run's pictures full size; the arrow keys go through them.
    func lookAt(_ pictures: [ChatPicture], from first: ChatPicture) async {
        await Self.look(
            through: pictures, from: first,
            file: { [self] in await file($0) },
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
            // Its own folder, so it has the name of the file it was read from, for Quick Look and a copy of it.
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kelp-chat-" + chat)
                .appendingPathComponent(picture.step.filter { $0.isLetter || $0.isNumber } + "-\(picture.index + 1)")
            let file = folder.appendingPathComponent((picture.name ?? String(localized: "Picture")) + "." + kind)
            return Logger.kelp("chat").attempt("writing a chat's picture") {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: file)
                return file
            }
        }.value
    }
}
