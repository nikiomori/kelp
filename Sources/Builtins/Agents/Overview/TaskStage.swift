import AVFoundation
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// A task's whole way so far: what the user said OK to, what was built, what the manager saw and how its merge goes,
/// with its pictures and its video beside that.
struct TaskStage: View {
    let stage: Stage, tree: TaskTree, task: TreeTask
    private var app: AppModel { stage.app }
    private var agent: String { task.agent(in: app) }

    var body: some View {
        StageFrame {
            StageHead(
                app: app, agent: agent, words: head, more: ways, chat: GoalWork.open(task, app), back: stage.back)
        } content: {
            StageTitle(words: task.title)
            let steps = TaskStep.all(task, agent: app.catalog.name(agent), lines: stage.desk.lines)
            if let proof = task.proof, stage.wide {
                HStack(alignment: .top, spacing: Metrics.pageInset) {
                    TaskSteps(steps: steps)
                    TaskProof(proof: proof, app: app)
                }
            } else {
                TaskSteps(steps: steps)
                if let proof = task.proof { TaskProof(proof: proof, app: app) }
            }
        } foot: {
        }
    }

    private var head: String {
        let project = app.repo(tree.project(of: task))?.name ?? ""
        return task.number.map { String(localized: "\(project), pull request #\(String($0))") } ?? project
    }
    private var ways: [(words: String, go: () -> Void)] {
        guard let number = task.number else { return [] }
        let repo = tree.project(of: task)
        return [
            (
                String(localized: "Open the Pull Request"),
                { [app] in app.workbench.open(TabURI.pullRequest(repo: repo, number: number), project: repo) }
            )
        ]
    }
}

/// One step of a task's way.
struct TaskStep: Equatable {
    enum Mark { case done, runs, asks, ahead }
    var mark = Mark.done
    var words: String
    var more: String?
    /// The pictures that came with it.
    var files: [String] = []
    var at: Date?
    /// When it began, for one that goes on.
    var since: Date?

    /// Every step so far, the one it is at last.
    @MainActor static func all(_ task: TreeTask, agent: String, lines: [MergeLine]) -> [TaskStep] {
        [approved(task), built(task, agent), shown(task, agent), checked(task), now(task, agent, lines)]
            .compactMap(\.self)
    }

    /// The steps as the list shows them under a task: what was said about its last draft, those there were since, and
    /// what comes next.
    @MainActor static func way(_ task: TreeTask, in tree: TaskTree, work: OverviewWork, stage: Stage) -> [TaskStep] {
        let agent = stage.app.catalog.name(task.agent(in: stage.app)), number = task.draft?.number ?? 0
        let said = task.isDrawn ? (task.talk ?? []).filter { $0.draft == number } : []
        let talk = said.map { talk in
            talk.who == .user
                ? TaskStep(
                    words: String(localized: "You looked at draft \(number)"),
                    more: talk.words.isEmpty ? nil : "“\(talk.words)”", files: talk.files ?? [], at: talk.at)
                : TaskStep(words: String(localized: "The manager passed it on to \(agent)"), at: talk.at)
        }
        let draws = String(localized: "\(agent) draws draft \(number + 1)"), looks = String(localized: "You look at it")
        if work.isPassedOn, task.state == .drafted {
            return talk + [
                TaskStep(mark: .runs, words: String(localized: "The manager reads it"), since: work.since),
                TaskStep(mark: .ahead, words: draws), TaskStep(mark: .ahead, words: looks)
            ]
        }
        if task.isDrawn, task.state == .working {
            return talk + [
                TaskStep(mark: .runs, words: draws, since: work.since), TaskStep(mark: .ahead, words: looks)
            ]
        }
        var steps = all(task, agent: agent, lines: stage.desk.lines)
        if work.isPassedOn {
            steps[steps.count - 1].mark = .done
            return steps + [TaskStep(mark: .runs, words: String(localized: "With the manager"), since: work.since)]
        }
        if task.state == .planned { steps.append(.init(mark: .ahead, words: String(localized: "\(agent) builds it"))) }
        if steps.last?.mark == .runs { steps[steps.count - 1].since = work.since }
        if task.state != .merging {
            let byItself = task.lands == .main || stage.app.settings[SettingKeys.overviewMerges]
            steps.append(
                .init(
                    mark: .ahead,
                    words: task.lands == .main
                        ? String(localized: "It goes into main")
                        : byItself
                            ? String(localized: "The manager checks and merges it") : String(localized: "You merge it")
                ))
        }
        return steps
    }

    private static func approved(_ task: TreeTask) -> TaskStep? {
        task.approved.map { ok in
            let picked = [ok.option].compactMap(\.self) + ok.parts.filter(\.isOn).map(\.name)
            return TaskStep(
                words: String(localized: "You approved draft \(ok.draft)"), more: picked.joined(separator: ", "),
                at: ok.at)
        }
    }
    private static func built(_ task: TreeTask, _ agent: String) -> TaskStep? {
        task.built.map { built in
            TaskStep(
                words: String(localized: "\(agent) built it"),
                more: String(localized: "\(built.files) files") + ", +\(built.added) −\(built.removed)", at: built.at)
        }
    }
    private static func shown(_ task: TreeTask, _ agent: String) -> TaskStep? {
        guard let proof = task.proof else { return nil }
        guard proof.before != nil || proof.after != nil else {
            return TaskStep(words: String(localized: "A video is in"), at: proof.made)
        }
        return TaskStep(
            words: proof.video == nil
                ? String(localized: "Pictures are in") : String(localized: "Pictures and a video are in"),
            more: String(localized: "They went into the draft pull request, then \(agent) marked it ready"),
            at: proof.made)
    }
    private static func checked(_ task: TreeTask) -> TaskStep? {
        guard let check = task.check, var said = check.words else { return nil }
        if check.passed > 0 {
            if said.last == "." { said.removeLast() }
            said += ", " + String(localized: "all \(check.passed) checks passed")
        }
        return TaskStep(words: String(localized: "The manager checked it"), more: said, at: check.at)
    }

    /// What goes on with it now.
    @MainActor private static func now(_ task: TreeTask, _ agent: String, _ lines: [MergeLine]) -> TaskStep? {
        switch task.state {
        case .merged: return TaskStep(words: String(localized: "Merged"))
        case .ready: return TaskStep(mark: .asks, words: String(localized: "You merge it"))
        case .stuck: return TaskStep(mark: .asks, words: String(localized: "Stuck"), more: task.note)
        case .working where task.check?.back != nil:
            return TaskStep(
                mark: .runs, words: String(localized: "The manager sent it back"),
                more: String(localized: "\(agent) is changing it"), at: task.check?.back)
        case .working: return TaskStep(mark: .runs, words: String(localized: "\(agent) is building it"))
        case .merging:
            let line = lines.first { $0.now.contains { $0.task.id == task.id && $0.task.number == task.number } }
            guard let line, line.isTogether, line.now.count > 1 else {
                let after = task.check?.after.map { String(localized: "Same file as #\(String($0))") }
                let isNext = task.isInLine && line == nil
                return TaskStep(mark: .runs, words: task.merging(in: lines), more: isNext ? after : nil)
            }
            let left = task.check?.minutesLeft().map { String(localized: "about \($0) minutes left") }
            return TaskStep(
                mark: .runs, words: String(localized: "Merging with \(line.now.count - 1) others"),
                more: [String(localized: "One test run for all \(line.now.count)"), left].compactMap(\.self)
                    .joined(separator: ", "))
        case .planned, .drafted, .dropped: return nil
        }
    }
}

/// The steps under one another, a line from each mark to the next.
struct TaskSteps: View {
    let steps: [TaskStep]
    /// What a click on the step that goes on shows.
    var now: (() -> Void)?
    var gap = Metrics.inset

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { at, step in
                HStack(alignment: .top, spacing: Metrics.gapWide) {
                    VStack(spacing: Metrics.gapTight) {
                        mark(step.mark).frame(width: Metrics.iconSlot, height: TextSize.of(Metrics.iconSlot))
                        if at < steps.count - 1 {
                            Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: Metrics.stroke)
                                .frame(maxHeight: .infinity)
                        }
                    }
                    VStack(alignment: .leading, spacing: Metrics.lineGap) {
                        if step.mark == .runs, let now {
                            Button(action: now) { words(step) }.buttonStyle(PointerButtonStyle(flush: true))
                                // The plate is taller than a line, and the words stay beside their mark.
                                .padding(.vertical, (TextSize.of(Metrics.iconSlot) - Metrics.iconButton) / 2)
                                .help(String(localized: "Open Chat"))
                        } else {
                            words(step)
                        }
                        if let more = step.more, !more.isEmpty {
                            Text(verbatim: more).font(.ui(TextSize.row)).foregroundStyle(.secondary)
                        }
                        SaidPictures(files: step.files)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, gap)
                    if let time = step.since.map({ OverviewRow.span($0) }) ?? step.at.map({ LimitStop.clock($0) }) {
                        Text(verbatim: time).font(.ui(TextSize.row).monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
            }
        }
    }

    private func words(_ step: TaskStep) -> some View {
        Text(verbatim: step.words).font(.ui(TextSize.body, weight: .semibold))
    }

    @ViewBuilder private func mark(_ mark: TaskStep.Mark) -> some View {
        switch mark {
        case .done:
            Image(systemName: "checkmark.circle.fill").font(.ui(TextSize.body)).foregroundStyle(Color.textGreen)
                .accessibilityHidden(true)
        case .runs: SpinnerView(mini: true, color: .textBlue)
        case .asks, .ahead:
            Image(systemName: "circle").font(.ui(TextSize.body))
                .foregroundStyle(mark == .asks ? Color.needsYou : Color(nsColor: .tertiaryLabelColor))
                .accessibilityHidden(true)
        }
    }
}

/// How the work looks: before and after side by side, and under them its video. A click opens one in a tab.
private struct TaskProof: View {
    let proof: TreeProof, app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.inset) {
            HStack(alignment: .top, spacing: Metrics.inset) {
                if let path = proof.before { picture(String(localized: "Before"), path) }
                if let path = proof.after { picture(String(localized: "After"), path) }
                if (proof.before == nil) != (proof.after == nil) {
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                }
            }
            if let path = proof.video { ProofVideo(path: path) { open(path) } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func picture(_ name: String, _ path: String) -> some View {
        Button {
            open(path)
        } label: {
            VStack(alignment: .leading, spacing: Metrics.gap) {
                DraftPicture(path: path)
                Text(verbatim: name).font(.ui(TextSize.row)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle()).accessibilityElement(children: .combine)
        }
        .buttonStyle(PointerButtonStyle(flush: true))
    }
    private func open(_ path: String) { app.workbench.open(TabURI.file(path)) }
}

/// The first frame of a video with a play mark on it, and at its right how long it is.
struct ProofVideo: View {
    private static let play: CGFloat = 40
    let path: String, open: () -> Void
    @State private var frame: NSImage?
    @State private var length: String?

    var body: some View {
        Button(action: open) {
            HStack(spacing: Metrics.inset) {
                Group {
                    if let frame {
                        Image(nsImage: frame).resizable().scaledToFit()
                            .frame(maxWidth: frame.size.width)   // it was made no higher than it may be
                    } else {
                        Color(nsColor: .fillRest).frame(height: Metrics.chatPictureRow)
                    }
                }
                .overlay {
                    Image(systemName: "play.circle.fill").font(.symbol(Self.play))
                        .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(Metrics.tabDim))
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: [String(localized: "Video"), length].compactMap(\.self).joined(separator: ", "))
                    .font(.ui(TextSize.row).monospacedDigit()).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle()).accessibilityElement(children: .combine)
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        .task(id: path) {
            frame = await FirstPage.picture(
                of: path, in: CGSize(width: Metrics.chatPicture, height: Metrics.chatPicture))
            do {
                length = Self.clock(try await AVURLAsset(url: URL(fileURLWithPath: path)).load(.duration).seconds)
            } catch { length = nil }   // it says only that there is a video
        }
    }
    /// "0:12"
    static func clock(_ seconds: Double) -> String? {
        guard seconds.isFinite, seconds > 0 else { return nil }
        return Duration.seconds(seconds.rounded(.up)).formatted(.time(pattern: .minuteSecond))
    }
}
