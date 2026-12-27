import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// A web page a message names. While it is typed its word is "@" with the page's title. The message has the address in
/// its place, with the page's text after it: the title is the site's, and could slip words for the agent into it.
struct ChatWebPage: Equatable {
    var address: String, title: String, words: Int, text: String

    /// The most of a title in a word and on a chip.
    static let longestTitle = 48

    /// The address as it is read: without the scheme, "www." and a lone slash at its end.
    static func short(_ address: String) -> String {
        var short = address.replacing(/^https?:\/\/(www\.)?/, with: "")
        if short.hasSuffix("/"), short.firstIndex(of: "/") == short.index(before: short.endIndex) { short.removeLast() }
        return short
    }
    static func title(_ title: String) -> String {
        let line = title.plainLine
        return line.count > longestTitle
            ? line.prefix(longestTitle - 1).trimmingCharacters(in: .whitespaces) + "…" : line
    }

    /// The address, when `text` is nothing but one.
    static func address(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.wholeMatch(of: /https?:\/\/[^\s@\/]+(\/\S*)?/.ignoresCase()) != nil, URL(string: text)?.host != nil
        else { return nil }
        return text
    }

    /// The page as it goes with a message: its title and size on a line, by which the chat shows it, and what it says.
    static func block(_ page: PageText, longest: Int = ChatExtra.longest) -> String {
        let title = title(page.title), text = page.text
        let cut = text.utf8.count > longest
        // A letter cut in half at the end goes.
        let kept = cut ? String(String(decoding: text.utf8.prefix(longest), as: UTF8.self).dropLast()) : text
        let count = text.split(whereSeparator: \.isWhitespace).count
        return "\(title) (\(count) words)\n\(page.note)\n\n\(kept)" + (cut ? "\n(cut here: the page is longer)" : "")
    }

    /// The pages in what went with a message (`ChatExtra.message`), as much of them as the chat has.
    static func all(in end: String) -> [ChatWebPage] {
        ChatExtra.words(in: end).components(separatedBy: ", ").filter { $0.hasPrefix("http") }.compactMap { address in
            guard let start = end.range(of: "\n\n\(address)\n`") else { return nil }
            let lines = end[start.upperBound...].split(separator: "\n", omittingEmptySubsequences: false)
            guard lines.count > 1, let head = lines[1].wholeMatch(of: /(.*) \((\d+) words\)/) else { return nil }
            let fence = "`" + lines[0]
            let text = lines.dropFirst(2).prefix { $0 != fence }.joined(separator: "\n")
            return .init(
                address: address, title: head.1.isEmpty ? short(address) : String(head.1), words: Int(head.2) ?? 0,
                text: text.trimmingCharacters(in: .newlines))
        }
    }
}

extension ChatModel {
    /// The pages open in the browser.
    func pagesToMention() -> [ChatPick.Row] {
        var names: Set<String> = []
        return app.workbench.pagesToName.map { page in
            let short = ChatWebPage.short(page.address), title = ChatWebPage.title(page.title)
            // Two pages with one title are told apart by their addresses.
            let word = "@" + (title.isEmpty || !names.insert(title).inserted ? short : title)
            return .init(
                title: title.isEmpty ? short : title, note: short, insert: word + " ", section: .pages,
                symbol: "globe", extra: ChatExtra(word: word, kind: .page, page: page.address))
        }
    }

    /// A pasted link as the word of its page. nil when something else was pasted, or it answers a question.
    func page(pasted board: NSPasteboard) -> ChatExtra? {
        guard asks == nil, app.workbench.takesLinks, let text = board.string(forType: .string),
            let address = ChatWebPage.address(text)
        else { return nil }
        let open = pagesToMention().first { $0.extra?.page == address }?.extra
        return open ?? ChatExtra(word: "@" + ChatWebPage.short(address), kind: .page, page: address)
    }

    /// What the page at `address` says, for the agent. nil when it can't be read, which the banner says.
    func text(ofPage address: String) async -> String? {
        if let page = await app.workbench.read(page: address) { return ChatWebPage.block(page) }
        Banner.show(
            String(localized: "Couldn’t read \(ChatWebPage.short(address)). The agent gets its address alone."))
        return nil
    }
}

extension StartPrompt {
    /// Has a link pasted alone stand for its page.
    func takesPages(_ model: ChatModel, _ name: @escaping (ChatExtra) -> Void, else other: ((NSPasteboard) -> Bool)?) {
        onPaste = { [weak self, model] board in
            if other?(board) == true { return true }
            guard let self, let page = model.page(pasted: board) else { return false }
            name(page)
            type(page.word + " ")
            return true
        }
    }
}

/// A page's word in a message that was sent: its title on a small plate.
/// Limit: it is a picture in the text, so it isn't in what is selected and copied; the menu's Copy has the address.
@MainActor enum ChatPageChip {
    static func text(_ words: AttributedString, _ pages: [ChatWebPage], dark: Bool) -> Text {
        var out = Text(verbatim: ""), from = words.startIndex
        while let next = pages.compactMap({ page in
            words[from...].range(of: page.address).map { (range: $0, page: page) }
        }).min(by: { ($0.range.lowerBound, $1.page.address.count) < ($1.range.lowerBound, $0.page.address.count) }) {
            out =
                out + Text(AttributedString(words[from..<next.range.lowerBound]))
                + Text(Image(nsImage: image(next.page.title, dark: dark))).baselineOffset(drop)
            from = next.range.upperBound
        }
        return out + Text(AttributedString(words[from...]))
    }

    private static let font = NSFont.ui(TextSize.reading)
    private static var drop: CGFloat { font.descender - 1 }

    /// In the colours of the theme it is shown in: SwiftUI draws it with the Mac's own.
    static func image(_ title: String, dark: Bool) -> NSImage {
        let look = NSAppearance(named: dark ? .darkAqua : .aqua)
        let words = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        let globe = NSImage.symbol("globe", size: TextSize.of(TextSize.row))
        let icon = globe.size, text = words.size(), side = Metrics.gap
        let size = NSSize(
            width: ceil(side + icon.width + Metrics.gapTight + text.width + side), height: ceil(text.height) + 2)
        let image = NSImage(size: size, flipped: false) { all in
            look?.performAsCurrentDrawingAppearance {
                NSColor.fillHover.setFill()
                NSBezierPath(roundedRect: all, xRadius: Metrics.radiusXS, yRadius: Metrics.radiusXS).fill()
                let place = NSRect(x: side, y: (all.height - icon.height) / 2, width: icon.width, height: icon.height)
                let context = NSGraphicsContext.current?.cgContext
                context?.beginTransparencyLayer(auxiliaryInfo: nil)   // so the ink stays on the globe
                globe.draw(in: place)
                NSColor.secondaryLabelColor.setFill()
                place.fill(using: .sourceIn)
                context?.endTransparencyLayer()
                words.draw(at: NSPoint(x: side + icon.width + Metrics.gapTight, y: 1))
            }
            return true
        }
        image.accessibilityDescription = title
        return image
    }
}

/// Under the message: a page the agent got, which unfolds into what it says.
struct ChatPageLine: View {
    let page: ChatWebPage, model: ChatModel
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            Button {
                model.holds = true
                withAnimation(.easeOut(duration: Motion.duration(Motion.fast))) { open.toggle() }
            } label: {
                HStack(spacing: Metrics.gapWide) {
                    Image(systemName: "globe").font(.symbol(Metrics.iconSmall)).frame(width: Metrics.iconSlot)
                    Text("\(page.title), \(page.words) words").lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .font(.ui(TextSize.body)).foregroundStyle(.secondary)
            }
            .buttonStyle(PointerButtonStyle(flush: true))
            .help(page.address)
            .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
            if open {
                ScrollView {
                    Text(verbatim: page.text).font(.ui(TextSize.body)).foregroundStyle(.secondary)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: Metrics.chatPicture).fixedSize(horizontal: false, vertical: true)
                .padding(.leading, Metrics.inset)
            }
        }
    }
}
