import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// The page's foot: the agent that manages the goals, what it said last and when, and Pause, which holds every goal. A
/// click on its words puts its chat on the stage, and one on its logo opens the menu of who it is.
struct OverviewStrip: View {
    let stage: Stage
    private var app: AppModel { stage.app }

    var body: some View {
        HStack(spacing: Metrics.gapWide) {
            OverviewMenu.Button(app: app) { [place = stage.place] in place.show($0) }.fixedSize()
            Button {
                stage.openManager?()
            } label: {
                HStack(spacing: Metrics.gapWide) {
                    Text("Manager").font(.ui(TextSize.body, weight: .semibold))
                    if let time = said.time {
                        Text(verbatim: LimitStop.clock(time)).font(.ui(TextSize.body).monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                    Text(verbatim: said.words).font(.ui(TextSize.body)).foregroundStyle(.secondary).lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle()).accessibilityElement(children: .combine)
            }
            .buttonStyle(PointerButtonStyle()).disabled(stage.openManager == nil)
            if !live.isEmpty {
                OtherButton(isPaused ? String(localized: "Go On") : String(localized: "Pause"), act: turn)
            }
        }
        .padding(.horizontal, Metrics.inset).frame(minHeight: TextSize.of(Metrics.panelHeader))
    }

    /// The goals that run or are held.
    private var live: [TaskTree] { app.trees.filter { [.running, .paused].contains($0.state) } }
    private var isPaused: Bool { !live.contains { $0.state == .running } }

    private var said: (words: String, time: Date?) {
        if app.settings[SettingKeys.overviewTalk] == "off" { return (String(localized: "Off"), nil) }
        if !live.isEmpty, isPaused {
            return (String(localized: "Paused. What runs finishes, nothing new starts."), nil)
        }
        guard let chat = app.workbench.overviewChat else {
            return (String(localized: "Write what needs doing, and it splits it into tasks."), nil)
        }
        if case .goal(let tree, _)? = stage.desk.needs.last(where: \.isNewTasks) {
            let count = tree.tasks.count { $0.state != .dropped }
            return (String(localized: "Made \(count) tasks from what you wrote"), tree.changed)
        }
        if case .draft(_, let task)? = stage.desk.needs.last(where: { if case .draft = $0 { true } else { false } }) {
            let agent = app.catalog.name(
                app.chat(of: task)?.agent ?? task.agent ?? app.settings[SettingKeys.defaultAgent])
            return (String(localized: "\(agent)’s draft of “\(task.title)” is ready for you"), task.draft?.made)
        }
        let does = chat.shownStatus == .working ? chat.running ?? chat.stepWords : nil
        if does == nil, let last = lastChecked { return last }
        let words = does ?? (chat.summary.isEmpty ? chat.statusWords : chat.summary)
        return (words.split(whereSeparator: \.isNewline).first.map(String.init) ?? "", chat.since)
    }

    /// What the manager found right last, while that waits for its merge.
    private var lastChecked: (words: String, time: Date?)? {
        let all = stage.desk.lines.flatMap { line in (line.now + line.next).map { (line, $0) } }
        guard
            let (line, one) = all.max(by: {
                $0.1.task.check?.at ?? $0.1.tree.made < $1.1.task.check?.at ?? $1.1.tree.made
            }),
            let number = one.task.number
        else { return nil }
        let words =
            line.holds(one).map {
                String(localized: "#\(String(number)) waits, it changes the same file as #\(String($0))")
            }
            ?? String(localized: "Checked #\(String(number)) and put it in line")
        return (words, one.task.check?.at)
    }

    private func turn() {
        let (app, trees, state) = (app, live, isPaused ? TaskTree.State.running : .paused)
        Task {
            for tree in trees where tree.state != state {
                guard await app.call(TreeTurn(id: tree.id, state: state)) != nil else { return }
            }
        }
    }
}
