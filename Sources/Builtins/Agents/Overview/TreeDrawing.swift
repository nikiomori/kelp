import Core
import DesignKit
import KelpKit
import SwiftUI

/// Where each task of a goal stands in its drawing: a column for each step from the start, so what stands in one column
/// can be done at the same time.
struct TreePlaces: Equatable {
    /// A task's column, and how far down it is, from 0 to 1.
    struct Place: Equatable { var column: Int, down: CGFloat }
    let of: [String: Place]
    /// How many columns there are, and the most tasks in one.
    let columns: Int, rows: Int

    init(_ tasks: [TreeTask]) {
        let known = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var depth: [String: Int] = [:]
        // kelpd lets no task wait for itself, however far round (`TaskTree.check`).
        func column(_ task: TreeTask) -> Int {
            if let found = depth[task.id] { return found }
            let found = (task.needs.compactMap { known[$0] }.map(column).max() ?? -1) + 1
            depth[task.id] = found
            return found
        }
        let columns = Dictionary(grouping: tasks, by: column)
        var places: [String: Place] = [:]
        for (at, column) in columns.sorted(by: { $0.key < $1.key }) {
            for (row, task) in column.enumerated() {
                // One alone in its column stands beside the middle of what it builds on.
                let above = column.count == 1 ? task.needs.compactMap { places[$0]?.down } : []
                let down =
                    above.isEmpty
                    ? (CGFloat(row) + 0.5) / CGFloat(column.count) : above.reduce(0, +) / CGFloat(above.count)
                places[task.id] = Place(column: at, down: down)
            }
        }
        of = places
        self.columns = columns.count
        rows = columns.values.map(\.count).max() ?? 0
    }
}

/// A goal's tasks as a drawing, each a card, with a line from what it builds on. Where the cards would be too narrow
/// they stand one under another, in the order they can start.
struct TreeDrawing: View {
    /// What a task's card says under its title, and the colour of its edge.
    struct Look {
        var words: String, edge = Color(nsColor: .tertiaryLabelColor)
        var isOut = false
    }
    private static let row: CGFloat = 84, narrowest: CGFloat = 150
    private static let gaps: CGFloat = 0.12, widest: CGFloat = 0.34   // of the width: the gaps together, a card at most

    let tasks: [TreeTask], app: AppModel
    /// Whether the page has the room for more than one column.
    let wide: Bool
    let look: (TreeTask) -> Look
    /// What a click does, or nil for a card that is only read.
    let click: (TreeTask) -> (() -> Void)?
    /// The line under it, told whether the tasks stand in columns.
    var hint: (Bool) -> String? = { _ in nil }
    @State private var width: CGFloat = 0

    var body: some View {
        let places = TreePlaces(tasks), count = CGFloat(max(places.columns, 1))
        let gap = count > 1 ? Self.gaps / (count - 1) : 0
        let card = min((1 - gap * (count - 1)) / count, Self.widest) * width
        let inColumns = wide && (width == 0 || card >= TextSize.of(Self.narrowest))
        Group {
            if inColumns {
                let height = CGFloat(places.rows) * TextSize.of(Self.row)
                ZStack {
                    lines(places, step: card + gap * width, card: card, height: height)
                    ForEach(tasks) { task in
                        if let place = places.of[task.id], width > 0 {
                            TreeCard(task: task, app: app, look: look(task), click: click(task))
                                .frame(width: card)
                                .frame(maxHeight: TextSize.of(Self.row) - Metrics.gapTight)   // two lines of each
                                .position(
                                    x: CGFloat(place.column) * (card + gap * width) + card / 2, y: place.down * height)
                        }
                    }
                }
                .frame(height: height).frame(maxWidth: .infinity)
            } else {
                VStack(spacing: Metrics.gapWide) {
                    ForEach(tasks.sorted { (places.of[$0.id]?.column ?? 0) < (places.of[$1.id]?.column ?? 0) }) {
                        TreeCard(task: $0, app: app, look: look($0), click: click($0))
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
        if wide, let words = hint(inColumns) { StageWords(words: words, quiet: true) }
    }

    private func lines(_ places: TreePlaces, step: CGFloat, card: CGFloat, height: CGFloat) -> some View {
        Path { path in
            for task in tasks {
                guard let to = places.of[task.id] else { continue }
                for need in task.needs {
                    guard let from = places.of[need] else { continue }
                    let start = CGPoint(x: CGFloat(from.column) * step + card, y: from.down * height)
                    let end = CGPoint(x: CGFloat(to.column) * step, y: to.down * height)
                    let bend = (end.x - start.x) / 2
                    path.move(to: start)
                    path.addCurve(
                        to: end, control1: CGPoint(x: start.x + bend, y: start.y),
                        control2: CGPoint(x: end.x - bend, y: end.y))
                }
            }
        }
        .stroke(Color(nsColor: .tertiaryLabelColor), lineWidth: Metrics.stroke).accessibilityHidden(true)
    }
}

/// A task's card: its title, who does it, and where it stands, with that state's colour along its left edge.
private struct TreeCard: View {
    let task: TreeTask, app: AppModel, look: TreeDrawing.Look
    let click: (() -> Void)?
    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous)
        Button {
            click?()
        } label: {
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                Text(verbatim: task.title).font(.ui(TextSize.body, weight: .semibold)).lineLimit(2)
                    .strikethrough(look.isOut).layoutPriority(1)
                HStack(alignment: .firstTextBaseline, spacing: Metrics.gapTight) {
                    TaskLogo(task: task, app: app)
                    Text(verbatim: look.words).lineLimit(2)
                }
                .font(.ui(TextSize.row)).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gapWide)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(ChoiceCardStyle(ground: Color(nsColor: .fillRest), hovered: hovered && click != nil))
        .overlay {
            shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: Metrics.hairline).allowsHitTesting(false)
            LeadingEdge().fill(look.edge).allowsHitTesting(false)
        }
        .opacity(look.isOut ? Metrics.unavailable : 1)
        .allowsHitTesting(click != nil)
        .onHover { hovered = $0 }
        .help("\(task.title)\n\(task.done)")
        .accessibilityElement(children: .combine)
        .accessibilityValue(look.isOut ? String(localized: "Left out") : "")
    }
}

/// The left edge of a card, as thick as a meter's bar and following its corners.
private struct LeadingEdge: Shape {
    func path(in rect: CGRect) -> Path {
        let card = RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous)
        return card.path(in: rect).subtracting(card.path(in: rect.offsetBy(dx: Metrics.meterThin, dy: 0)))
    }
}

/// The logo of the agent a task is for: the one named for it, or the project's usual one.
struct TaskLogo: View {
    let task: TreeTask, app: AppModel
    var body: some View {
        AgentLogo(app: app, agent: app.chat(of: task)?.agent ?? task.agent ?? app.settings[SettingKeys.defaultAgent])
            // A drawn mark has no baseline of its own.
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - Metrics.lineGap }
    }
}
