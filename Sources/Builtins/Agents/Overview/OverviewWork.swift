import Core
import DesignKit
import KelpKit
import SwiftUI

/// Something at work: a chat, a task with or without its chat yet.
struct OverviewWork: Identifiable {
    var session: Session?, tree: TaskTree?, task: TreeTask?
    /// The chat's project, where it is at no task.
    var place = ""
    /// Whether the manager is at it: at what the user said about its draft, or at why it is stuck.
    var isPassedOn = false
    var id: String { task.flatMap { task in tree.map { "\($0.id)/\(task.id)" } } ?? session?.id ?? "" }

    @MainActor func project(_ app: AppModel) -> String {
        tree.flatMap { tree in task.map { app.repo(tree.project(of: $0))?.name ?? "" } } ?? place
    }
    @MainActor func agent(_ app: AppModel) -> String? { session?.agent ?? task?.agent(in: app) }

    /// Since when it does what it does now.
    var since: Date? {
        if isPassedOn, task?.state == .drafted { return task?.talk?.last?.at }
        if session?.continueAt != nil { return nil }
        return session?.since
    }

    /// What happens with it now, in plain words. `lines` are the merges as they stand.
    @MainActor func does(_ lines: [MergeLine]) -> String {
        if isPassedOn { return String(localized: "With the manager") }
        if let task {
            switch task.state {
            case .planned: return String(localized: "Starts next")
            case .merging: return task.merging(in: lines)
            case .working where session != nil && task.isDrawn:
                let number = (task.draft?.number ?? 0) + 1
                return number == 1
                    ? String(localized: "Draws a draft") : String(localized: "Draws draft \(number)")
            default: break
            }
        }
        if let session, let at = LimitStop.continues(session) {
            return String(localized: "Continues at \(LimitStop.clock(at))")
        }
        return Self.does(session)
    }

    /// What a chat at work does now, as someone would say who never saw a command.
    @MainActor static func does(_ chat: Session?) -> String {
        guard let chat else { return String(localized: "Starting…") }
        if let line = chat.followLine { return line }
        let doing = chat.running != nil ? .running : chat.step?.doing
        switch doing {
        case .running: return ran(chat.running ?? chat.step?.what ?? "")
        case .editing, .writing: return String(localized: "Changes files")
        case .reading, .searching: return String(localized: "Reads the project")
        case nil: return String(localized: "Working")
        }
    }
    /// By the words that aren't quoted, and not by a folder's name.
    static func ran(_ command: String) -> String {
        let words = command.replacing(/"[^"]*"|'[^']*'|\b(?:cd|ls|mkdir|rm|cat|rg|grep)\s[^;&|]*/, with: "")
        func has(_ any: Regex<Substring>) -> Bool { words.contains(any) }
        if has(/(?:^|[\s:])(?:tests?|e2e|pytest|jest|vitest|rspec|ctest)(?=$|[\s:;&|])/) {
            return String(localized: "Runs the tests")
        }
        if has(/(?:^|[\s:])(?:build|make|xcodebuild|tsc|webpack|compile)(?=$|[\s:;&|])/) {
            return String(localized: "Builds it")
        }
        return String(localized: "Runs a command")
    }
}

/// Something at work: what it does in blue, or in orange that it needs the user, and for how long. A click on a task
/// opens its steps under it, and one on a chat at no task opens that. A right-click has the way to a task's chat, and
/// ends its following or its waiting for a limit.
struct AtWorkRow: View {
    let stage: Stage, work: OverviewWork
    private var app: AppModel { stage.app }
    private var isOpen: Bool { work.task != nil && stage.place.unfolded.contains(work.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RowButton(act: click) {
                OverviewRow(
                    app: app, agent: work.agent(app), name: work.task?.title ?? work.session?.displayTitle ?? "",
                    project: work.project(app),
                    does: asks ? String(localized: "Needs you") : work.does(stage.desk.lines),
                    color: asks ? .textOrange : Color(nsColor: .textBlue),
                    time: work.since.map { OverviewRow.span($0) } ?? "")
            }
            .accessibilityValue(
                work.task == nil ? "" : isOpen ? String(localized: "Expanded") : String(localized: "Collapsed"))
            if isOpen, let tree = work.tree, let task = work.task {
                let steps = TaskStep.way(task, in: tree, work: work, stage: stage)
                TaskSteps(steps: steps, now: now(task), gap: Metrics.blockGap)
                    .padding(.horizontal, Metrics.chatGap).padding(.top, Metrics.gap).transition(.opacity)
            }
        }
        .background {
            if isOpen {
                RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous)
                    .fill(Color(nsColor: .fillRest))
            }
        }
        .padding(.vertical, isOpen ? Metrics.gap : 0)
        .contextMenu { menu }
    }

    private var asks: Bool { work.session.map { [.waiting, .error].contains($0.shownStatus) } == true }

    private func click() {
        if work.task != nil, !asks {
            stage.place.unfolded.formSymmetricDifference([work.id])
        } else {
            openChat?()
        }
    }
    private var openChat: (() -> Void)? {
        work.session.map { chat in { [app] in Task { await OverviewDesk.open(chat, app) } } }
    }
    /// What a click on the step it is at shows: the line of merges it stands in, or its chat.
    private func now(_ task: TreeTask) -> (() -> Void)? {
        if task.isInLine { return { [place = stage.place] in place.show(.merges) } }
        return work.isPassedOn ? stage.openManager : openChat
    }

    @ViewBuilder private var menu: some View {
        if let openChat { Button(String(localized: "Open Chat"), action: openChat) }
        if let session = work.session, session.followed {
            Button(String(localized: "Stop Following")) {
                Task { await app.call(SessionFollow(id: session.id, on: false)) }
            }
        }
        if let session = work.session, session.continueAt != nil {
            Button(String(localized: "Cancel")) {
                Task { await app.call(SessionContinueAt(id: session.id, at: nil)) }
            }
        }
    }
}
