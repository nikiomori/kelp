import Core
import DesignKit
import Foundation
import KelpKit
import SwiftUI

/// The merges of every project that has tasks: what goes in now, what comes after it and why it waits. A click on a
/// pull request shows its task's whole way (`TaskStage`).
struct MergeStage: View {
    let stage: Stage
    private var app: AppModel { stage.app }

    var body: some View {
        let lines = stage.desk.lines, count = lines.reduce(0) { $0 + $1.now.count + $1.next.count }
        StageFrame(below: stage.below) {
            StageHead(
                app: app, agent: stage.managerAgent, words: String(localized: "Merges, looked after by the manager"),
                back: stage.back)
        } content: {
            StageTitle(
                words: count == 0
                    ? String(localized: "Nothing is on its way")
                    : String(localized: "\(count) pull requests are on their way"))
            StageWords(
                words: String(
                    localized: """
                        Those that touch different files share one test run. The others wait for the one before them.
                        """))
            VStack(alignment: .leading, spacing: 0) {
                ForEach(lines) { line in
                    lane(line.project) { track(line) }
                }
                ForEach(idle(beside: lines), id: \.project) { project, words in
                    lane(project) {
                        Text(verbatim: words).font(.ui(TextSize.body)).foregroundStyle(.secondary)
                    }
                }
            }
        } foot: {
        }
    }

    private func lane(_ project: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            Divider()
            HStack(spacing: Metrics.gap) {
                if let path = app.repo(project)?.path {
                    Image(nsImage: ProjectIcon.image(for: path, app: app)).resizable().scaledToFit()
                        .frame(width: Metrics.iconSlot, height: Metrics.iconSlot).accessibilityHidden(true)
                }
                Text(verbatim: app.repo(project)?.name ?? "").font(.ui(TextSize.body, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
            }
            content()
        }
        .padding(.bottom, Metrics.inset)
    }

    /// What goes in now, and at its right, or under it in a narrow page, what comes next.
    private func track(_ line: MergeLine) -> some View {
        let way =
            stage.wide
            ? AnyLayout(HStackLayout(spacing: Metrics.gapWide)) : AnyLayout(VStackLayout(spacing: Metrics.gapWide))
        return way {
            box(Self.now(line), color: Color(nsColor: .textBlue), width: Metrics.stroke) {
                ForEach(line.now) { car($0) }
            }
            if !line.next.isEmpty {
                Image(systemName: stage.wide ? "arrow.right" : "arrow.down").font(.ui(TextSize.body))
                    .foregroundStyle(.tertiary).accessibilityHidden(true)
                box(String(localized: "Next (merges)", defaultValue: "Next"), color: nil, width: Metrics.hairline) {
                    ForEach(line.next) { one in
                        car(one)
                        if let number = line.holds(one) {
                            Text("Same file as #\(String(number))").font(.ui(TextSize.row)).foregroundStyle(.secondary)
                                .padding(.leading, Metrics.gapTight)
                        }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
    /// "Testing together, 2 min left", or what is left of that.
    static func now(_ line: MergeLine, at now: Date = Date()) -> String {
        guard line.isTogether else { return String(localized: "Merging") }
        guard let left = line.now.first?.task.check?.minutesLeft(now) else {
            return String(localized: "Testing together")
        }
        return String(localized: "Testing together, \(left) min left")
    }

    private func box(
        _ words: String, color: Color?, width: CGFloat, @ViewBuilder _ content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            Text(verbatim: words).font(.ui(TextSize.row).monospacedDigit())
                .foregroundStyle(color.map(AnyShapeStyle.init) ?? AnyShapeStyle(.secondary))
                .padding(.leading, Metrics.gapTight)
            content()
        }
        .padding(Metrics.gapWide).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.radiusLG, style: .continuous)
                .strokeBorder(color ?? Color(nsColor: .separatorColor), lineWidth: width).allowsHitTesting(false)
        }
    }

    private func car(_ one: MergeTask) -> some View {
        MergeCar(app: app, one: one) { [place = stage.place] in place.show(.task(one.tree.id, one.task.id)) }
    }

    /// The other projects with a task at work or merged today, and what goes on there.
    private func idle(beside lines: [MergeLine]) -> [(project: String, words: String)] {
        let tasks = app.trees.filter { $0.state != .stopped }.flatMap { tree in
            tree.tasks.map { MergeTask(tree: tree, task: $0) }
        }
        return app.repos.filter { repo in !lines.contains { $0.project == repo.id } }.compactMap { repo in
            let here = tasks.filter { $0.project == repo.id }
            let merged = here.count {
                $0.task.state == .merged && (app.chat(of: $0.task)?.landed ?? .distantPast) >= stage.model.today
            }
            return Self.idle(merged: merged, works: here.filter { $0.task.isAtWork }.map(\.task)).map { (repo.id, $0) }
        }
    }
    static func idle(merged: Int, works: [TreeTask]) -> String? {
        let nothing = String(localized: "Nothing in line.")
        if merged > 0 { return nothing + " " + String(localized: "\(merged) merged today.") }
        guard let first = works.first else { return nil }
        return nothing + " "
            + (first.state == .merging
                ? String(localized: "The manager checks “\(first.title)”.")
                : String(localized: "“\(first.title)” is still being written."))
    }
}

/// A pull request in the line: its number, its task's name and the agent that wrote it.
private struct MergeCar: View {
    let app: AppModel, one: MergeTask, show: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: show) {
            HStack(spacing: Metrics.gap) {
                Text(verbatim: "#\(one.task.number ?? 0)").foregroundStyle(.secondary).monospacedDigit()
                Text(verbatim: one.task.title).fontWeight(.medium).frame(maxWidth: .infinity, alignment: .leading)
                AgentLogo(app: app, agent: one.task.agent(in: app))
            }
            .font(.ui(TextSize.body)).lineLimit(1)
            .padding(.horizontal, Metrics.gapWide).frame(minHeight: TextSize.of(Metrics.rowMenu))
        }
        .buttonStyle(ChoiceCardStyle(ground: Color(nsColor: .fillRest), hovered: hovered)).onHover { hovered = $0 }
        .accessibilityElement(children: .combine)
    }
}

extension TreeCheck {
    /// How many minutes the joint test run still takes, going by what the checks took before. Nil once that is over.
    func minutesLeft(_ now: Date = Date()) -> Int? {
        guard let left = ends?.timeIntervalSince(now), left > 0 else { return nil }
        return Int((left / 60).rounded(.up))
    }
}

extension TreeTask {
    /// The agent at it: its chat's, or the one it is for.
    @MainActor func agent(in app: AppModel) -> String {
        app.chat(of: self)?.agent ?? agent ?? app.settings[SettingKeys.defaultAgent]
    }
}
