import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// The small window by a link in a chat while the pointer rests on it: the page it leads to, or what is in the file.
/// It goes as soon as the pointer leaves the link, so it is only for looking.
@MainActor
final class ChatGlance: NSResponder {
    static let page = NSSize(width: Metrics.codeCardWidth, height: 278)   // a window's proportions, under the address

    /// A link in the texts on screen, and the line of it that the pointer is on, in its text's field.
    struct Link: Equatable {
        let url: URL, field: NSTextField, rect: NSRect
        static func == (left: Self, right: Self) -> Bool { left.url == right.url && left.field === right.field }
    }

    let card = HoverPopover()
    private let model: ChatModel
    private weak var host: NSView?
    /// The link under the pointer. It stays that when a click or a key puts the window away, which then doesn't come
    /// back until the pointer has left.
    private(set) var link: Link?

    init(_ model: ChatModel, in host: NSView) {
        (self.model, self.host) = (model, host)
        super.init()
        card.onClose = { [weak card] in card?.popover.contentViewController = nil }   // the page stops with it
        host.addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self))
        // The words moved from under the pointer, or the window it was in is no longer the one in use: neither is told
        // of as the pointer's moving.
        for name in [NSView.boundsDidChangeNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(moved), name: name, object: nil)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    isolated deinit { card.close() }

    @objc private func moved(_ note: Notification) {
        guard let link else { return }
        let from = note.object as AnyObject?
        if from === host?.window || (from as? NSView).map(link.field.isDescendant) == true { leave() }
    }

    override func mouseMoved(with event: NSEvent) { point(at: event.locationInWindow) }
    override func mouseExited(with event: NSEvent) { leave() }

    /// The pointer is at a place in the window.
    func point(at place: NSPoint) {
        let found = host.flatMap { Self.link(at: place, in: $0) }
        guard found != link else { return }
        leave()
        guard let found else { return }
        link = found
        card.open { [weak self] in await self?.show(found) }
    }

    /// The pointer is on no link.
    func leave() {
        link = nil
        card.close()
    }

    private func show(_ link: Link) async {
        guard let look = await model.look(at: link.url), !Task.isCancelled, link == self.link,
            link.field.window != nil, let host
        else { return }
        card.show(
            Popover.host(ChatGlanceCard(look: look, ground: model.app.themes.terminalBackground)),
            relativeTo: host.convert(link.rect, from: link.field), of: host, edge: host.isFlipped ? .minY : .maxY)
        // The pointer is the chat's, also where the window lies over it.
        card.popover.contentViewController?.view.window?.ignoresMouseEvents = true
    }

    /// The link at a place in the window. SwiftUI has each text in a field, whose words say where they lead.
    static func link(at place: NSPoint, in host: NSView) -> Link? {
        // From the window down: what lies over the chat has the pointer there.
        guard let hit = host.window?.contentView?.superview?.hitTest(place), hit.isDescendant(of: host),
            let field = ChatSelectionView.field(of: hit)
        else { return nil }
        let words = field.attributedStringValue, whole = NSRange(location: 0, length: words.length)
        var leads = false
        words.enumerateAttribute(.link, in: whole) { to, _, stop in
            if to != nil { (leads, stop.pointee) = (true, true) }
        }
        guard leads else { return nil }   // long code isn't laid out at each move over it
        let text = ChatSelectionView.Laid(field), at = field.convert(place, from: nil)
        let glyph = text.layout.glyphIndex(for: at, in: text.box)
        var line = NSRange()
        let used = text.layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: &line)
        guard used.contains(at) else { return nil }
        var all = NSRange()
        guard
            let to = words.attribute(
                .link, at: text.layout.characterIndexForGlyph(at: glyph), longestEffectiveRange: &all,
                in: whole),
            let url = to as? URL ?? (to as? String).flatMap(URL.init(string:))
        else { return nil }
        let part = NSIntersectionRange(line, text.layout.glyphRange(forCharacterRange: all, actualCharacterRange: nil))
        return Link(url: url, field: field, rect: text.layout.boundingRect(forGlyphRange: part, in: text.box))
    }
}

/// What a link's window shows, and the line under it. `unopened`: a page nobody asked for, by its whole address alone.
enum ChatLook {
    case page(NSView, String), file(PreviewModel, String), unopened(String)
}

extension ChatModel {
    /// Whether a page is asked for before anybody clicked or read its address. An agent wrote that, maybe tricked by
    /// what it read: what follows a "?" or stands before an "@" can carry something out of the project, or work once.
    /// Limit: a path can carry it too, but every page has one.
    static func opensUnasked(_ url: URL) -> Bool { url.query() == nil && url.user() == nil }

    /// What there is to see of a link. nil for one that opens another app or a chat, for a file that isn't there, and
    /// on a host for what is there: seeing it would copy the file here or forward a port.
    func look(at url: URL) async -> ChatLook? {
        guard let session else { return nil }
        let cwd = session.currentDir
        if ["http", "https"].contains(url.scheme?.lowercased()) {
            if TerminalPaths.host(cwd) != nil, BrowserWords.isLoopback(host: url.host()) { return nil }
            guard Self.opensUnasked(url) else { return .unopened(url.absoluteString) }
            let ground = app.themes.terminalBackground
            return app.workbench.preview(page: url, size: ChatGlance.page, ground: ground).map {
                .page($0, ChatWebPage.short(url.absoluteString))
            }
        }
        guard url.isFileURL || url.scheme == nil, TerminalPaths.host(cwd) == nil else { return nil }
        var line = url.fragment.flatMap { $0.hasPrefix("L") ? Int($0.dropFirst()) : nil }
        let path = url.path(percentEncoded: false), elsewhere = app.repos.map(\.path)
        // It stats files: off the main thread, so a slow volume doesn't stall the window.
        let found = await Task.detached { TerminalPaths.resolve(path, cwd: cwd, elsewhere: elsewhere) }.value
        guard let found else { return nil }
        line = line ?? found.line
        var file = PreviewModel(path: found.path, line: line, cwd: cwd, app: app)
        await file.load(worktree: nil, above: ChatGlanceFile.above, most: ChatGlanceFile.most)
        if file.image == nil, file.lines.isEmpty {   // it ends before that line by now: its start
            file = PreviewModel(path: found.path, line: nil, cwd: cwd, app: app)
            await file.load(worktree: nil, above: ChatGlanceFile.above, most: ChatGlanceFile.most)
        }
        let place = file.folder.isEmpty ? file.name : file.folder + "/" + file.name
        return .file(file, place + (file.line.map { ":\($0)" } ?? ""))
    }
}

struct ChatGlanceCard: View {
    private static let side: CGFloat = 10   // the address, in from the window's edges
    private static let most = 20   // lines of an address that stands alone
    let look: ChatLook, ground: NSColor

    var body: some View {
        switch look {
        case .page(let view, let address): window(Held(view: view), over: address)
        case .file(let file, let address): window(ChatGlanceFile(file: file), over: address)
        case .unopened(let address):
            Text(verbatim: address).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                .lineLimit(Self.most).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                .padding(Self.side).frame(width: ChatGlance.page.width, alignment: .leading)
        }
    }

    private func window(_ content: some View, over address: String) -> some View {
        VStack(spacing: 0) {
            content.frame(width: ChatGlance.page.width, height: ChatGlance.page.height, alignment: .topLeading)
                .background(Color(nsColor: ground)).clipped()
            Divider()
            Text(verbatim: address).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, Self.side)
                .frame(width: ChatGlance.page.width, height: TextSize.of(Metrics.statusBar), alignment: .leading)
        }
    }

    private struct Held: NSViewRepresentable {
        let view: NSView
        func makeNSView(context: Context) -> NSView { view }
        func updateNSView(_ view: NSView, context: Context) {}
    }
}

/// What is in a file, around the line its link names: its lines in the editor's colours, or its picture.
struct ChatGlanceFile: View {
    /// The lines shown over the one named, and in all: as many as the window has room for.
    static let above = 6, most = 18
    private static let numberColumn: CGFloat = 34   // a line's number
    private static let row: CGFloat = 15   // a line
    private static let longest = 400   // letters of a line: far past the window's edge
    let file: PreviewModel

    var body: some View {
        if let image = file.image {
            Image(nsImage: image).resizable().scaledToFit().padding(Metrics.popoverInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let words = Self.inked(file.lines.map(\.text), (file.name as NSString).pathExtension)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(zip(file.lines, words)), id: \.0.id) { line, words in
                    HStack(spacing: Metrics.gapWide) {
                        Text(verbatim: line.number.map(String.init) ?? "").foregroundStyle(.tertiary)
                            .frame(width: Self.numberColumn, alignment: .trailing)
                        Text(words).foregroundStyle(Color(nsColor: .labelColor)).fixedSize()
                    }
                    .frame(width: ChatGlance.page.width, height: TextSize.of(Self.row), alignment: .leading)
                    .background(
                        line.number != nil && line.number == file.line
                            ? Color(nsColor: .fillTint(.controlAccentColor)) : .clear)
                }
            }
            .font(.uiMono(TextSize.caption)).padding(.vertical, Metrics.gap)
        }
    }

    /// The lines in the colours of their language, which `ending` names.
    static func inked(_ lines: [String], _ ending: String) -> [AttributedString] {
        let whole = lines.map { $0.filter { !$0.isNewline }.prefix(longest) }.joined(separator: "\n")
        let text = ChatCode.Inked().text(whole, ending)
        return text.characters.split(separator: "\n", omittingEmptySubsequences: false).map {
            AttributedString(text[$0.startIndex..<$0.endIndex])
        }
    }
}
