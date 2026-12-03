import AppKit

/// A page's column of sources under headings, as Finder's sidebar is (the Tasks tab's lists, Artifacts Overview's
/// sources): a heading can't be chosen, a row says how many it holds, and the chosen source's row stays chosen across a
/// reload. A page's list subclasses it for its sources' rows (`view(for:)`, most often through `cell`).
@MainActor
open class SourceList<Source: Hashable>: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    public enum Row: Equatable {
        case heading(String)
        case source(Source)
        public var source: Source? { if case .source(let source) = self { source } else { nil } }
    }

    public let table = KeyTable()
    public private(set) var rows: [Row] = []
    /// How many each source holds, as the last `show` was told.
    public private(set) var counts: [Source: Int] = [:]
    private let chosen: () -> Source
    private let choose: (Source) -> Void

    /// `chosen` is the source on show, and `choose` shows another when its row is chosen.
    public init(label: String, chosen: @escaping () -> Source, choose: @escaping (Source) -> Void) {
        self.chosen = chosen
        self.choose = choose
        super.init()
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel(label)
    }

    /// Lists `next`, keeping the chosen source's row chosen, or none: a stale highlight would be a row a click can't
    /// choose. When `fading` coming or going is the only change, it fades in or out and the rows under it slide rather
    /// than jump.
    public func show(_ next: [Row], counts: [Source: Int], fading: Row? = nil) {
        self.counts = counts
        let old = rows
        rows = next
        if let fading, old != next, old.filter({ $0 != fading }) == next.filter({ $0 != fading }), table.window != nil {
            table.beginUpdates()
            if let at = old.firstIndex(of: fading) { table.removeRows(at: [at], withAnimation: .effectFade) }
            if let at = next.firstIndex(of: fading) { table.insertRows(at: [at], withAnimation: .effectFade) }
            table.endUpdates()
            table.reloadData(forRowIndexes: IndexSet(integersIn: 0..<rows.count), columnIndexes: [0])
        } else {
            table.reloadData()
        }
        if let at = rows.firstIndex(of: .source(chosen())) {
            if table.selectedRow != at { table.selectRowIndexes([at], byExtendingSelection: false) }
        } else {
            table.deselectAll(nil)
        }
    }

    /// A source's row. By default its name and count beside an empty mark.
    open func view(for source: Source) -> NSView { cell(NSView(), "\(source)", source) }

    /// A source's row: `icon`, its `title`, and how many it holds at the end, in orange and bold while `waits` and
    /// more than none. `number` false leaves the count unsaid on screen; it is still read out.
    public func cell(_ icon: NSView, _ title: String, _ source: Source, waits: Bool = false, number: Bool = true)
        -> NSView
    {
        let name = NSTextField.label(title, font: .ui(TextSize.row))
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let count = counts[source] ?? 0, orange = waits && count > 0
        let shown = NSTextField.label(
            count > 0 && number ? "\(count)" : "",
            font: .uiDigits(TextSize.caption, weight: orange ? .semibold : .regular),
            color: orange ? .textOrange : .secondaryLabelColor)
        shown.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = NSStackView(views: [icon, name, NSView(), shown])
        row.spacing = Metrics.gap
        row.edgeInsets = NSEdgeInsets(top: 0, left: Metrics.inset, bottom: 0, right: Metrics.inset)
        row.setAccessibilityElement(true)
        row.setAccessibilityLabel(count > 0 ? "\(title), \(count)" : title)
        return row
    }

    public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let heading = rows[row].source == nil
        return ListRowView(lights: { _ in !heading })
    }
    public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { rows[row].source != nil }
    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        TextSize.of(rows[row].source == nil ? Metrics.rowSection : Metrics.row)
    }
    public func tableViewSelectionDidChange(_ notification: Notification) {
        guard rows.indices.contains(table.selectedRow), let source = rows[table.selectedRow].source, source != chosen()
        else { return }
        choose(source)
    }
    public func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .heading(let text): SectionHeading(text)
        case .source(let source): view(for: source)
        }
    }
}

/// A page with its sources down its left (Tasks, Artifacts Overview), laid out by hand, edge to edge: `bar` on top,
/// `sources` at their width on the left, a line, then `bars` and `content` taking the rest. Stacks' gravity left the
/// content a sliver wide or a few rows tall.
@MainActor
public func sourceLayout(bar: NSView, sources: NSView, bars: NSView, content: NSView) -> NSView {
    let root = NSView(), rule = NSBox()
    rule.boxType = .separator
    for part in [bar, sources, rule, bars, content] {
        part.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(part)
    }
    NSLayoutConstraint.activate([
        bar.topAnchor.constraint(equalTo: root.topAnchor),
        bar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
        bar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        sources.topAnchor.constraint(equalTo: bar.bottomAnchor),
        sources.leadingAnchor.constraint(equalTo: root.leadingAnchor),
        sources.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        sources.widthAnchor.constraint(equalToConstant: Metrics.sourceList),
        rule.topAnchor.constraint(equalTo: bar.bottomAnchor),
        rule.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        rule.leadingAnchor.constraint(equalTo: sources.trailingAnchor),
        rule.widthAnchor.constraint(equalToConstant: Metrics.hairline),   // a line: unsized, it took the content's room
        bars.topAnchor.constraint(equalTo: bar.bottomAnchor),
        bars.leadingAnchor.constraint(equalTo: rule.trailingAnchor),
        bars.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        content.topAnchor.constraint(equalTo: bars.bottomAnchor),
        content.leadingAnchor.constraint(equalTo: rule.trailingAnchor),
        content.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        content.bottomAnchor.constraint(equalTo: root.bottomAnchor)
    ])
    return root
}
