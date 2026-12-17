import AppKit
import DesignKit

/// The pages an agent can be asked to make (Make, on the start page and in the "+" menu). Each starts the default agent
/// with a line that sends it to `kelp artifact guide`, for the user to finish with what to make.
enum Make {
    struct Kind: Sendable {
        let id: String, title: String, symbol: String, help: String
        /// The agent's line, when it isn't "Make a <id>".
        var line: String?
    }

    static let kinds = [
        Kind(
            id: "doc", title: String(localized: "Doc"), symbol: "doc.text",
            help: String(localized: "A page to read and keep")),
        Kind(
            id: "review", title: String(localized: "Review"), symbol: "checklist",
            help: String(localized: "Choices you answer on the page")),
        Kind(
            id: "slides", title: String(localized: "Slides"), symbol: "play.rectangle",
            help: String(localized: "A deck to present")),
        Kind(
            id: "design", title: String(localized: "Design"), symbol: "square.grid.2x2",
            help: String(localized: "Screens side by side")),
        Kind(
            id: "dashboard", title: String(localized: "Dashboard"), symbol: "chart.bar",
            help: String(localized: "Numbers at a glance")),
        Kind(
            id: "motion", title: String(localized: "Motion"), symbol: "film",
            help: String(localized: "A video drawn as a page")),
        Kind(
            id: "proof", title: String(localized: "Proof"), symbol: "checkmark.seal",
            help: String(localized: "Pictures that a change works")),
        Kind(
            id: "system", title: String(localized: "Design System"), symbol: "paintpalette",
            help: String(localized: "Colours, fonts and parts from a website, brand files or the project’s code"),
            line: "Make the project's design system (kelp artifact guide design system) from ")
    ]

    /// The line the agent gets; the user writes what the page is about after it. It stays in English, because it's the
    /// agent's instruction.
    static func line(_ kind: Kind) -> String { kind.line ?? "Make a \(kind.id) (kelp artifact guide \(kind.id)): " }

    /// Adds the kinds as menu items, after a "Make" heading unless they're its submenu. Each item calls `start` with
    /// its line.
    @MainActor static func addItems(to menu: NSMenu, heading: Bool = true, start: @escaping @MainActor (String) -> Void)
    {
        if heading { menu.addItem(.sectionHeader(title: String(localized: "Make"))) }
        for kind in kinds {
            let item = menu.add(kind.title) { start(line(kind)) }
            item.show(.symbol(kind.symbol))
            item.toolTip = kind.help
        }
    }
}

/// Make's choices for a built-in (the empty state of Artifacts). The default agent starts in the focused pane with the
/// line typed in, for the user to finish, as from "+".
@MainActor package func makeMenu(_ app: AppModel) -> NSMenu {
    let menu = NSMenu()
    Make.addItems(to: menu) { line in
        guard let starter = app.workbench.starter else {
            NSSound.beep()
            return
        }
        starter.newAgent(prompt: line, draft: true)
    }
    return menu
}

/// Make on the start page, in the foot of the field it fills: a "Make" caption, then a grey word for each kind, so the
/// row reads "Make a Doc, a Review…". A word only puts a line in the field, so it has no plate and comes up to full ink
/// under the pointer, as the page's names do. The words wrap onto another row when the field is too narrow for them
/// (AppKit's stack views don't wrap), shared out evenly over the rows, so none ends alone on a line; the field grows by
/// a row.
@MainActor
final class MakeWords: NSView {
    static let apart: CGFloat = 14   // between two words, which have no plates to part them
    let caption = NSTextField.label(String(localized: "Make"), font: .ui(TextSize.caption), color: .secondaryLabelColor)
    let words: [PointerButton]
    init(pick: @escaping (Make.Kind) -> Void) {
        words = Make.kinds.map { kind in
            let word = PointerButton(title: kind.title) { pick(kind) }
            word.font = .ui(TextSize.row)
            word.bare = true
            word.tints = (rest: .secondaryLabelColor, hover: .labelColor)
            word.toolTip = kind.help
            word.setAccessibilityLabel(String(localized: "Make a \(kind.title)"))
            word.setAccessibilityHelp(kind.help)
            return word
        }
        super.init(frame: .zero)
        items.forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    private var items: [NSView] { [caption] + words }

    /// The items' indices in rows at `width`, `apart` from each other: as many rows as wrapping them in order takes,
    /// and of those layouts the one in the narrowest width, which shares the items out most evenly.
    static func rows(_ widths: [CGFloat], in width: CGFloat) -> [[Int]] {
        let count = wrapped(widths, in: width).count
        guard count > 1 else { return wrapped(widths, in: width) }
        var (low, high) = (widths.max() ?? 0, width)   // the narrowest width that still takes `count` rows
        while high - low > 1 {
            let middle = ((low + high) / 2).rounded()
            if wrapped(widths, in: middle).count > count { low = middle } else { high = middle }
        }
        return wrapped(widths, in: high)
    }

    /// The items in order, a row taking those that fit in `width`.
    private static func wrapped(_ widths: [CGFloat], in width: CGFloat) -> [[Int]] {
        var rows: [[Int]] = [], used: CGFloat = 0
        for (index, item) in widths.enumerated() {
            if let row = rows.last, !row.isEmpty, used + apart + item <= width {
                rows[rows.count - 1].append(index)
                used += apart + item
            } else {
                rows.append([index])
                used = item
            }
        }
        return rows
    }

    /// Each item's frame at `width`: its row's items `apart` and centred on the row's line, rows a gap apart.
    private func frames(_ width: CGFloat) -> [NSRect] {
        let sizes = items.map(\.fittingSize)
        var frames = [NSRect](repeating: .zero, count: sizes.count), top: CGFloat = 0
        for row in Self.rows(sizes.map(\.width), in: width) {
            let height = row.map { sizes[$0].height }.max() ?? 0
            var left: CGFloat = 0
            for index in row {
                let size = sizes[index]
                frames[index] = NSRect(
                    x: left, y: top + ((height - size.height) / 2).rounded(), width: size.width, height: size.height)
                left += size.width + Self.apart
            }
            top += height + Metrics.gap
        }
        return frames
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: frames(bounds.width).map(\.maxY).max() ?? 0)
    }

    /// A new width can take another row, or one fewer.
    override func setFrameSize(_ newSize: NSSize) {
        let wider = newSize.width != frame.width
        super.setFrameSize(newSize)
        if wider { invalidateIntrinsicContentSize() }
    }

    override func layout() {
        super.layout()
        for (item, frame) in zip(items, frames(bounds.width)) { item.frame = frame }
    }
}
