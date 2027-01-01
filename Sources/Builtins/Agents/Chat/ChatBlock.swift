import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import os

/// One block of an answer, and for a quote the blocks in it.
struct ChatBlock: View {
    let block: ChatMarkdown.Block, files: [String: URL], code: Color, needle: String, model: ChatModel
    /// All pictures of the answer: Quick Look's arrow keys go through them.
    let pictures: [String]
    @Environment(\.answerScale) private var scale

    var body: some View {
        if case .code = block {
            drawn.environment(\.layoutDirection, .leftToRight)
        } else {
            drawn.reads(as: block.texts.first.map { String($0.characters) } ?? "")
        }
    }

    static func isPicture(_ file: URL) -> Bool { FilePreviews.pictures.contains(file.pathExtension.lowercased()) }

    /// The files of the pictures in `blocks`, from the first to the last.
    static func pictures(_ blocks: [ChatMarkdown.Block], _ files: [String: URL]) -> [String] {
        blocks.flatMap(\.pictures).compactMap { files[$0] }.filter(isPicture).map(\.path)
    }

    @ViewBuilder private var drawn: some View {
        switch block {
        case .text(let text, let heading):
            words(text, heading.map { $0 < 3 ? TextSize.heading : TextSize.reading }, bold: heading != nil)
        case .item(let text, let mark, let depth): item(mark, depth, .firstTextBaseline) { words(text) }
        case .quote(let blocks, let note):
            VStack(alignment: .leading, spacing: Metrics.gapWide) {
                if let note {
                    HStack(spacing: Metrics.gap) {
                        Image(systemName: note.symbol).font(.symbol(Metrics.iconPoint))
                            .frame(width: Metrics.iconSlot)
                        Text(verbatim: note.name).font(.chat(TextSize.reading * scale, weight: .semibold))
                    }
                    .foregroundStyle(Color(nsColor: note.color))
                    .accessibilityElement(children: .combine).textSelection(.disabled)
                }
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    ChatBlock(
                        block: block, files: files, code: code, needle: needle, model: model, pictures: pictures)
                }
            }
            .foregroundStyle(note == nil ? .secondary : .primary)
            .padding(.leading, Metrics.inset)
            .overlay(alignment: .leading) {
                Rectangle().fill(Color(nsColor: note?.color ?? .separatorColor)).frame(width: Metrics.strokeBold)
            }
        case .picture(let text, let path, let mark, let depth):
            if let file = files[path], Self.isPicture(file) {
                let picture = AnswerPicture(
                    file: URL(fileURLWithPath: file.path), shows: String(text.characters), row: pictures, model: model)
                if depth == 0 { picture } else { item(mark, depth, .top) { picture } }
            } else if depth == 0 {
                words(text)
            } else {
                item(mark, depth, .firstTextBaseline) { words(text) }
            }
        case .code(let text, let language?) where ChatDrawings.draws(language):
            ChatDrawing(text: text, language: language, needle: needle, model: model)
        case .code(let text, let language): ChatCode(text: text, language: language, needle: needle, model: model)
        case .rule: Divider()
        case .table(let rows): ChatTable(rows: rows, files: files, code: code, needle: needle)
        }
    }

    private func item(
        _ mark: String?, _ depth: Int, _ alignment: VerticalAlignment, @ViewBuilder _ content: () -> some View
    ) -> some View {
        HStack(alignment: alignment, spacing: Metrics.gap) {
            sign(mark).textSelection(.disabled).foregroundStyle(.secondary).frame(
                minWidth: Metrics.appIcon, alignment: .trailing)
            content()
        }
        .padding(.leading, CGFloat(depth - 1) * Metrics.pageInset)
    }

    /// What stands before a list's item.
    @ViewBuilder private func sign(_ mark: String?) -> some View {
        switch mark {
        case ChatMarkdown.done:
            Image(systemName: "checkmark.square").font(.symbol(Metrics.iconPoint))
                .accessibilityLabel(String(localized: "Done"))
        case ChatMarkdown.open:
            Image(systemName: "square").font(.symbol(Metrics.iconPoint))
                .accessibilityLabel(String(localized: "Not Done"))
        default: Text(verbatim: mark ?? "").font(.chat(TextSize.reading * scale).monospacedDigit())
        }
    }

    private func words(_ text: AttributedString, _ size: CGFloat? = nil, bold: Bool = false) -> some View {
        AnswerWords(
            text: text, files: files, code: code, needle: needle, size: size ?? TextSize.reading, bold: bold)
    }
}

/// Words of an answer: the files they name are links, and what find looks for is marked.
struct AnswerWords: View {
    let text: AttributedString, files: [String: URL], code: Color, needle: String
    var size = TextSize.reading, bold = false
    @Environment(\.drawings) private var drawings
    @Environment(\.drawnLook) private var look
    @Environment(\.answerScale) private var scale
    @State private var shown: ChatDrawings.Shown?

    var body: some View {
        let formulas = formulas
        drawn(formulas).lineSpacing(Metrics.readingGap).fixedSize(horizontal: false, vertical: true)
            .task(id: formulas) {
                shown = drawings?.shows(formulas)
                drawings?.want(formulas)
            }
    }

    /// The formulas among the words. None while they are looked through for something in one.
    private var formulas: [ChatDrawings.Key] {
        guard let look, text.runs.contains(where: { $0[ChatFormula.self] != nil }) else { return [] }
        return text.runs.compactMap { run in
            let words = String(text[run.range].characters)
            let isFound = !needle.isEmpty && words.localizedCaseInsensitiveContains(needle)
            return run[ChatFormula.self] == nil || isFound ? nil : .init(source: words, look: look)
        }
    }

    /// The words with their formulas drawn, each once it is there.
    private func drawn(_ formulas: [ChatDrawings.Key]) -> Text {
        let text = inked, font = Font.chat(size * scale, weight: bold ? .semibold : .regular)
        var out = Text(verbatim: ""), from = text.startIndex, left = formulas[...]
        for run in text.runs where !left.isEmpty && run[ChatFormula.self] != nil {
            guard let key = left.first, String(text[run.range].characters) == key.source else { continue }
            left.removeFirst()
            guard let picture = drawings?.picture(key) else { continue }
            out =
                out + Text(AttributedString(text[from..<run.range.lowerBound]))
                + Text(Image(nsImage: picture.image)).baselineOffset(-picture.drop)
            from = run.range.upperBound
        }
        return (out + Text(AttributedString(text[from...]))).font(font)
    }

    private var inked: AttributedString {
        var text = ChatWords.linked(text, files)
        for run in text.runs where run.inlinePresentationIntent?.contains(.code) == true {
            if run.link == nil { text[run.range].foregroundColor = code }
            text[run.range].font = .chatMono(TextSize.row * scale)
        }
        return ChatWords.marked(text, needle)
    }
}

extension ChatNote {
    var name: String {
        switch self {
        case .note: String(localized: "Note", comment: "Over a paragraph that calls for attention")
        case .tip: String(localized: "Tip", comment: "Over a paragraph that calls for attention")
        case .important: String(localized: "Important", comment: "Over a paragraph that calls for attention")
        case .warning: String(localized: "Warning")
        case .caution: String(localized: "Caution", comment: "Over a paragraph that warns of harm")
        }
    }
    var symbol: String {
        switch self {
        case .note: "info.circle"
        case .tip: "lightbulb"
        case .important: "exclamationmark.bubble"
        case .warning: "exclamationmark.triangle"
        case .caution: "exclamationmark.octagon"
        }
    }
    var color: NSColor {
        switch self {
        case .note: .textBlue
        case .tip: .textGreen
        case .important: .textPurple
        case .warning: .textOrange
        case .caution: .textRed
        }
    }
}

/// A picture an answer shows, as wide as its words; a click opens it full size in Quick Look, among the others.
private struct AnswerPicture: View {
    let file: URL, shows: String, row: [String], model: ChatModel
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image = image ?? model.shown[file]?.image, image.size.height > 0 {
                PictureFace(image: image, shows: shows, alone: true, open: open) { file }
            } else {
                Text(verbatim: shows).font(.chat(TextSize.reading)).textSelection(.disabled)
            }
        }
        .task(id: file) { image = await model.picture(file) }
    }

    private func open() { Task { await model.look(at: file.path, among: row) } }
}

extension ChatModel {
    /// A picture an answer names, kept while the chat is shown and read again once its file changes.
    func picture(_ file: URL) async -> NSImage? {
        let changed = await Task.detached {
            Logger.kelp("chat").attempt("reading an answer's picture") {
                try FileManager.default.attributesOfItem(atPath: file.path)
            }?[.modificationDate] as? Date
        }.value
        if let kept = shown[file], kept.changed == changed { return kept.image }
        let small = await Task.detached { () -> CGImage? in
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1600,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            return CGImageSourceCreateWithURL(file as CFURL, nil).flatMap {
                CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary)
            }
        }.value
        // An SVG isn't read by ImageIO.
        let image = small.map { NSImage(cgImage: $0, size: .zero) } ?? NSImage(contentsOf: file)
        shown[file] = image.map { ($0, changed) }
        return image
    }
}

extension View {
    /// Lays it out from the side `words` are read from, over the width there is.
    func reads(as words: String) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, ChatWords.isRightToLeft(words) ? .rightToLeft : .leftToRight)
    }
}
