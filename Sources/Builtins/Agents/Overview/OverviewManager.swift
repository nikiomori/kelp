import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// Under the field it is written to in: the agent that manages the goals, what it did last and when, and Pause while
/// tasks run, which holds every goal. A click on its words opens its chat, and one on its logo the menu of who it is.
struct OverviewManager: View {
    let stage: Stage
    private var app: AppModel { stage.app }

    var body: some View {
        let said = said
        HStack(spacing: Metrics.gapTight) {
            OverviewMenu.Button(app: app) { [place = stage.place] in place.show($0) }.fixedSize()
            Button {
                stage.openManager?()
            } label: {
                HStack(spacing: Metrics.gapWide) {
                    Text("Manager").fontWeight(.semibold).fixedSize()
                    Text(verbatim: said.words).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                    if let time = said.time {
                        Text(verbatim: LimitStop.clock(time)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                    }
                }
                .contentShape(Rectangle()).accessibilityElement(children: .combine)
            }
            .buttonStyle(PointerButtonStyle()).disabled(stage.openManager == nil)
            if !live.isEmpty {
                Button(isPaused ? String(localized: "Go On") : String(localized: "Pause"), action: turn)
                    .buttonStyle(PointerButtonStyle()).fixedSize().padding(.leading, Metrics.gapWide)
            }
        }
        .font(.ui(TextSize.body)).padding(.leading, Metrics.gapWide).padding(.trailing, Metrics.chatGap)
    }

    /// The goals that run or are held.
    private var live: [TaskTree] { app.trees.filter { [.running, .paused].contains($0.state) } }
    private var isPaused: Bool { !live.contains { $0.state == .running } }

    var said: (words: String, time: Date?) {
        if app.settings[SettingKeys.overviewTalk] == "off" { return (String(localized: "Off"), nil) }
        if !live.isEmpty, isPaused {
            return (String(localized: "Paused. What runs finishes, nothing new starts."), nil)
        }
        guard let chat = app.workbench.overviewChat else {
            return (String(localized: "Write what needs doing, and it splits it into tasks."), nil)
        }
        switch chat.shownStatus {
        case .working: return (String(localized: "Working"), chat.since)
        case .waiting: return (String(localized: "Asks you something"), chat.since)
        case .error: return (chat.statusWords, chat.since)
        default: break
        }
        let last = Self.deeds(app).max { $0.time < $1.time }
        // A turn that left no trace in the tasks was an answer.
        if let turn = chat.turnAt, turn > last?.time ?? .distantPast {
            return (String(localized: "Answered you"), chat.since)
        }
        return last ?? (String(localized: "Write what needs doing, and it splits it into tasks."), nil)
    }

    /// What it did, as far as the tasks tell: the ones it made, the drafts it gave the user, what of the user's it
    /// passed on, and what it found right.
    static func deeds(_ app: AppModel) -> [(words: String, time: Date)] {
        app.trees.flatMap { tree -> [(words: String, time: Date)] in
            let count = tree.tasks.count { $0.state != .dropped }
            let made =
                tree.state == .draft && count > 0
                ? [(String(localized: "Made \(count) tasks from what you wrote"), tree.changed ?? tree.made)] : []
            return made + tree.tasks.flatMap { deeds($0, app) }
        }
    }
    private static func deeds(_ task: TreeTask, _ app: AppModel) -> [(words: String, time: Date)] {
        let agent = app.catalog.name(task.agent(in: app)), title = task.title
        var deeds: [(words: String, time: Date)] = []
        if let draft = task.draft {
            let words =
                draft.number == 1
                ? String(localized: "Gave you \(agent)’s draft of “\(title)”")
                : String(localized: "Gave you \(agent)’s draft \(draft.number) of “\(title)”")
            deeds.append((words, draft.made))
        }
        if let passed = task.talk?.last(where: { $0.who == .manager }) {
            deeds.append((String(localized: "Passed your words about “\(title)” on to \(agent)"), passed.at))
        }
        if let check = task.check, check.words != nil, let at = check.at {
            let words =
                task.state == .merged
                ? String(localized: "Checked and merged “\(title)”") : String(localized: "Put “\(title)” in line")
            deeds.append((words, at))
        }
        return deeds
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
