import AppKit
import DesignKit
import EditorKit
import KelpKit
import SwiftUI

/// A formula in a line of words. Until it is drawn, and in find and what is copied, it is its source.
enum ChatFormula: AttributedStringKey {
    typealias Value = Bool
    static let name = "kelp.formula"
}

extension ChatMarkdown.Block {
    /// The block with the formulas `MarkdownMath` took out of its text. One that stands alone is a block of `math`.
    func with(_ formulas: [(tex: String, display: Bool)]) -> Self {
        let mark = /\x{E000}(\d+)\x{E001}/
        func source(_ found: Substring) -> String? {
            Int(found).flatMap { formulas.indices.contains($0) ? formulas[$0] : nil }.map {
                let sign = $0.display ? "$$" : "$"
                return sign + $0.tex + sign
            }
        }
        switch self {
        case .text(let text, nil):
            let words = String(text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            if let index = words.wholeMatch(of: mark).flatMap({ Int($0.1) }), formulas.indices.contains(index),
                formulas[index].display
            {
                return .code(formulas[index].tex.trimmingCharacters(in: .whitespacesAndNewlines), language: "math")
            }
        case .code(let text, let language):
            return .code(text.replacing(mark) { source($0.1) ?? "" }, language: language)
        case .quote(let blocks, let note): return .quote(blocks.map { $0.with(formulas) }, note)
        default: break
        }
        return mapped { text in
            var text = text
            while let found = String(text.characters).firstMatch(of: mark),
                let range = text.range(of: String(found.0)), let source = source(found.1)
            {
                var attributes = text[range].runs.first?.attributes ?? .init()
                attributes.inlinePresentationIntent = (attributes.inlinePresentationIntent ?? []).union(.code)
                attributes[ChatFormula.self] = true
                text.replaceSubrange(range, with: AttributedString(source, attributes: attributes))
            }
            return text
        }
    }
}

extension EnvironmentValues {
    /// The app's drawings, and the colours and the size of the words around one.
    @Entry var drawings: ChatDrawings?
    @Entry var drawnLook: ChatDrawings.Look?
    /// More of the block may come, so it isn't drawn yet.
    @Entry var isStillWritten = false
}

/// The diagrams and formulas of the chats as pictures, drawn once each. All that is asked for meanwhile is drawn
/// together next. In a new size or new colours each stays as it was until it is drawn anew, so nothing blinks.
@MainActor
@Observable
final class ChatDrawings {
    struct Look: Hashable { var ink: NSColor, ground: NSColor, dark: Bool, size: CGFloat }
    /// `source` is Markdown: a block, or a formula in its `$`.
    struct Key: Hashable { var source: String, look: Look }
    enum Drawn { case picture(PagePicture), failed }

    /// Past `most` the oldest that no view shows are forgotten, and drawn again when shown.
    private(set) var made: [Key: Drawn] = [:]
    private static let most = 300
    @ObservationIgnored private var order: [Key] = []
    @ObservationIgnored private var waiting: [Key] = []
    @ObservationIgnored private var isDrawing = false
    /// The newest picture of each source, in whatever look.
    @ObservationIgnored private var newest: [String: Key] = [:]
    /// How many views show each source (`Shown`).
    @ObservationIgnored private var shown: [String: Int] = [:]
    /// Those that couldn't be drawn: they are words from the start while that is tried again.
    @ObservationIgnored private var failed: Set<String> = []
    /// What was read of the block still being written, by its chat. The answer that comes in its place is another view.
    @ObservationIgnored private var written: [String: String] = [:]
    @ObservationIgnored private lazy var drawer = PageDrawer(folder: nil)

    static func draws(_ language: String) -> Bool { ["mermaid", "math"].contains(language.lowercased()) }

    static func look(on ground: NSColor, dark: Bool) -> Look {
        var look = Look(ink: .labelColor, ground: ground, dark: dark, size: ChatText.of(TextSize.reading))
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            guard let ink = NSColor.labelColor.usingColorSpace(.sRGB),
                let page = ground.usingColorSpace(.sRGB)?.withAlphaComponent(1)
            else { return }
            // The label colour is see-through: on the page it's this.
            look.ground = page
            look.ink = page.blended(withFraction: ink.alphaComponent, of: ink.withAlphaComponent(1)) ?? ink
        }
        return look
    }

    /// The sources in `blocks` that show as pictures.
    func sources(_ blocks: [ChatMarkdown.Block], _ look: Look, _ needle: String, _ isWritten: Bool) -> Set<String> {
        blocks.enumerated().reduce(into: []) { found, next in
            switch next.element {
            case .code(let text, let language?)
            where Self.draws(language) && !(isWritten && next.offset == blocks.count - 1):
                if picture(text, language, look, needle) != nil { found.insert(text) }
            case .quote(let inside, _): found.formUnion(sources(inside, look, needle, false))
            default: break
            }
        }
    }

    /// The picture of a block. None while it is looked through for something in it.
    func picture(_ text: String, _ language: String, _ look: Look, _ needle: String) -> PagePicture? {
        guard needle.isEmpty || !text.localizedCaseInsensitiveContains(needle),
            let picture = picture(Self.key(text, language, look))
        else { return nil }
        return picture
    }

    func picture(_ key: Key) -> PagePicture? {
        for key in [key, newest[key.source]] {
            if let key, case .picture(let picture)? = made[key] { return picture }
        }
        return nil
    }

    /// Whether the place of a block is kept empty while it is drawn: nobody read its words yet.
    func isComing(_ key: Key, _ text: String, in chat: String) -> Bool {
        let isRead = written[chat].map { !$0.isEmpty && text.hasPrefix($0) } == true
        return made[key] == nil && !isRead && !failed.contains(key.source)
    }

    func reads(_ text: String, in chat: String) {
        written[chat] = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Keeps the pictures of what a view shows while it lives.
    @MainActor final class Shown {
        private let sources: Set<String>, drawings: ChatDrawings
        fileprivate init(_ sources: Set<String>, _ drawings: ChatDrawings) {
            (self.sources, self.drawings) = (sources, drawings)
            for source in sources { drawings.shown[source, default: 0] += 1 }
        }
        isolated deinit {
            for source in sources {
                let left = drawings.shown[source, default: 1] - 1
                drawings.shown[source] = left > 0 ? left : nil
                if left == 0 { drawings.forgetFailed(source) }
            }
        }
    }
    func shows(_ keys: [Key]) -> Shown { Shown(Set(keys.map(\.source)), self) }

    /// It may have been the web page that failed, so it is tried again when it is shown again.
    private func forgetFailed(_ source: String) {
        let gone = order.filter {
            guard $0.source == source, case .failed? = made[$0] else { return false }
            return true
        }
        guard !gone.isEmpty else { return }
        failed.insert(source)
        for key in gone { made[key] = nil }
        order.removeAll(where: gone.contains)
    }

    static func key(_ text: String, _ language: String, _ look: Look) -> Key {
        Key(source: ChatMarkdown.fenced(text, language.lowercased()), look: look)
    }

    func want(_ keys: [Key]) {
        let new = keys.filter { made[$0] == nil && !waiting.contains($0) }
        // Of the sizes gone through only the last is drawn. One with no picture yet may wait elsewhere in its own look.
        let passed = Set(new.map(\.source).filter { newest[$0] != nil })
        waiting = waiting.filter { !passed.contains($0.source) } + new
        guard !isDrawing, !waiting.isEmpty else { return }
        isDrawing = true
        Task {
            while let look = waiting.first?.look {
                let next = waiting.filter { $0.look == look }
                waiting.removeAll { $0.look == look }
                await draw(next, look)
            }
            isDrawing = false
        }
    }

    private func draw(_ keys: [Key], _ look: Look) async {
        // As wide as they want to be: what is wider than the chat scrolls.
        let objects = keys.map { PageObject(source: $0.source, width: 2400) }
        let text = CodeEditor.PageText(
            size: look.size, line: (look.size * 1.5).rounded(), color: look.ink, background: look.ground)
        let pictures = await drawer.draw(objects, text: text, dark: look.dark, inked: true)
        var all = made
        for (key, object) in zip(keys, objects) {
            all[key] = pictures[object].map(Drawn.picture) ?? .failed
            if pictures[object] != nil { newest[key.source] = key }
        }
        order += keys
        let free = order.filter { shown[$0.source] == nil || newest[$0.source] != nil && newest[$0.source] != $0 }
        let gone = Set(free.prefix(max(0, order.count - Self.most)))
        for old in gone {
            all[old] = nil
            if newest[old.source] == old { newest[old.source] = nil }
        }
        order.removeAll(where: gone.contains)
        made = all
    }
}

/// A diagram or a formula of an answer as a still picture. What can't be drawn stays as its source.
struct ChatDrawing: View {
    let text: String, language: String, needle: String, model: ChatModel
    @Environment(\.drawings) private var drawings
    @Environment(\.drawnLook) private var look
    @Environment(\.isStillWritten) private var isWritten
    @Environment(\.messageMenu) private var messageMenu
    @State private var wasRead = false
    @State private var shown: ChatDrawings.Shown?

    var body: some View {
        let key = look.map { ChatDrawings.key(text, language, $0) }
        Group {
            if !isWritten, let look, let picture = drawings?.picture(text, language, look, needle) {
                ChatSideways {
                    Image(nsImage: picture.image).accessibilityLabel(Text(verbatim: text))
                }
                .contextMenu {
                    Button(String(localized: "Copy Picture")) { copyPicture(picture.image, bytes: nil, type: nil) }
                    Button(String(localized: "Copy Source")) { copyText(text) }
                    messageMenu
                }
            } else {
                // Its place is kept while it is drawn; words that were read already don't go before the picture comes.
                let isComing = !isWritten && !wasRead && key.map { drawings?.isComing($0, text, in: model.id) } == true
                ChatCode(text: text, language: language, needle: needle, model: model).opacity(isComing ? 0 : 1)
            }
        }
        .task(id: [AnyHashable(key), AnyHashable(isWritten)]) {
            shown = key.flatMap { drawings?.shows([$0]) }
            if isWritten {
                wasRead = true
                drawings?.reads(text, in: model.id)
                // Drawn once it stops growing, so that the picture is there when the answer is whole.
                guard await model.passed(.milliseconds(400)) else { return }
            }
            if let key { drawings?.want([key]) }
        }
    }
}
