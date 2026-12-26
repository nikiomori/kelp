import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import os

/// One block of an answer, and for a quote the blocks in it.
struct ChatBlock: View {
    let block: ChatMarkdown.Block, files: [String: URL], code: Color, needle: String, model: ChatModel

    var body: some View {
        if case .code = block {
            drawn.environment(\.layoutDirection, .leftToRight)
        } else {
            drawn.reads(as: block.texts.first.map { String($0.characters) } ?? "")
        }
    }

    static func isPicture(_ file: URL) -> Bool { TerminalPaths.images.contains(file.pathExtension.lowercased()) }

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
                        Text(verbatim: note.name).font(.ui(TextSize.reading, weight: .semibold))
                    }
                    .foregroundStyle(Color(nsColor: note.color))
                    .accessibilityElement(children: .combine).textSelection(.disabled)
                }
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    ChatBlock(block: block, files: files, code: code, needle: needle, model: model)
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
                    file: URL(fileURLWithPath: file.path), shows: String(text.characters), model: model)
                if depth == 0 { picture } else { item(mark, depth, .top) { picture } }
            } else if depth == 0 {
                words(text)
            } else {
                item(mark, depth, .firstTextBaseline) { words(text) }
            }
        case .code(let text, let language): ChatCode(text: text, language: language, needle: needle, model: model)
        case .rule: Divider()
        case .table(let rows): table(rows)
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
        default: Text(verbatim: mark ?? "").font(.ui(TextSize.reading).monospacedDigit())
        }
    }

    private func words(_ text: AttributedString, _ size: CGFloat? = nil, bold: Bool = false) -> some View {
        var text = ChatWords.linked(text, files)
        for run in text.runs where run.inlinePresentationIntent?.contains(.code) == true {
            if run.link == nil { text[run.range].foregroundColor = code }
            text[run.range].font = .uiMono(TextSize.row)
        }
        return Text(ChatWords.marked(text, needle)).font(
            .ui(size ?? TextSize.reading, weight: bold ? .semibold : .regular)
        )
        .lineSpacing(Metrics.readingGap).fixedSize(horizontal: false, vertical: true)
    }

    /// Its columns are as wide as their words; a table wider than the chat scrolls.
    private func table(_ rows: [[AttributedString]]) -> some View {
        ViewThatFits(in: .horizontal) {
            grid(rows)
            ScrollView(.horizontal, showsIndicators: false) { grid(rows) }
        }
        .padding(.vertical, Metrics.gap)
    }

    private func grid(_ rows: [[AttributedString]]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: Metrics.pageInset, verticalSpacing: Metrics.gapWide) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                        // A date or a name broken in two is hard to read; a sentence takes more lines.
                        let short = cell.characters.count <= 24
                        words(cell, bold: index == 0)
                            .frame(
                                idealWidth: short ? nil : Metrics.popoverWidth, maxWidth: short ? nil : .infinity,
                                alignment: .leading
                            )
                            .fixedSize(horizontal: short, vertical: true)
                    }
                }
                if index < rows.count - 1 {   // the one under the head is stronger
                    Divider().overlay(index == 0 ? Color(nsColor: .tertiaryLabelColor) : .clear)
                        .gridCellUnsizedAxes(.horizontal)
                }
            }
        }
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

/// A picture an answer shows, as wide as its words; a click opens it full size in Quick Look.
private struct AnswerPicture: View {
    let file: URL, shows: String, model: ChatModel
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image = image ?? model.shown[file]?.image, image.size.height > 0 {
                Button {
                    PathQuickLook.show(file)
                } label: {
                    Image(nsImage: image).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous)
                                .strokeBorder(Color(nsColor: .separatorColor))
                        }
                }
                .buttonStyle(PointerButtonStyle(flush: true))
                .frame(
                    maxWidth: min(1, Metrics.chatPicture / image.size.height) * image.size.width, alignment: .leading
                )
                .help(shows).accessibilityLabel(shows)
            } else {
                Text(verbatim: shows).font(.ui(TextSize.reading)).textSelection(.disabled)
            }
        }
        .task(id: file) { image = await model.picture(file) }
    }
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
