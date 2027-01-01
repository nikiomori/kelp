import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// What a conversation on the page is about.
enum TalkSubject {
    case manager(Session?), goal(TaskTree), task(TaskTree, TreeTask, Session?), chat(Session)

    /// nil for one that is gone, and for a page that is no conversation.
    @MainActor init?(_ page: OverviewPlace.Page, _ app: AppModel) {
        func tree(_ id: String) -> TaskTree? { app.trees.first { $0.id == id && $0.state != .stopped } }
        switch page {
        case .manager: self = .manager(app.workbench.overviewChat)
        case .goal(let id):
            guard let tree = tree(id) else { return nil }
            self = .goal(tree)
        case .task(let id, let task):
            guard let tree = tree(id), let task = tree[task], task.state != .dropped else { return nil }
            self = .task(tree, task, app.chat(of: task))
        case .lone(let id):
            guard let chat = app.session(id) else { return nil }
            self = .chat(chat)
        default: return nil
        }
    }

    /// The chats whose words it shows.
    @MainActor func chats(_ app: AppModel) -> [Session] {
        switch self {
        case .manager(let chat): [chat].compactMap(\.self)
        case .goal(let tree): ([app.workbench.overviewChat] + tree.tasks.map { app.chat(of: $0) }).compactMap(\.self)
        case .task(_, _, let chat): [chat].compactMap(\.self)
        case .chat(let chat): [chat]
        }
    }
}

/// A conversation: who it is with, everything said, what waits for the user as its last message, and the field to
/// write in at the foot.
struct TalkPage: View {
    static let column: CGFloat = 660, head: CGFloat = 54
    private static let most = 60   // messages before the rest is folded
    let stage: Stage, page: OverviewPlace.Page, subject: TalkSubject
    let field: OverviewField?
    @State private var isWhole = false
    private var app: AppModel { stage.app }
    private var place: OverviewPlace { stage.place }

    /// Whether nothing was ever said to the manager, and nothing of its is open.
    static func isFirst(_ stage: Stage) -> Bool {
        stage.app.workbench.overviewChat == nil && stage.place.sent[""]?.isEmpty != false
            && stage.asks(on: .manager).isEmpty
    }

    var body: some View {
        Group {
            if case .manager = subject, Self.isFirst(stage) { first } else { conversation }
        }
        .background { TalkReads(chats: subject.chats(app) + works, reader: place.reader, app: app) }
    }

    /// The agents at work beside it whose last words are shown there.
    private var works: [Session] {
        stage.beside ? stage.desk.works.compactMap(\.session).filter(OverviewWork.reads) : []
    }

    /// Before anything was said there is the field alone. Writing there starts the manager.
    private var first: some View {
        VStack(spacing: Metrics.blockGap) {
            Text("What should we do?").font(.ui(TextSize.hero, weight: .semibold)).accessibilityAddTraits(.isHeader)
            foot
            FirstFacts(app: app, model: stage.model) { [field, place] in
                guard let field, !place.sending else { return }
                field.said.words = $0
                field.submit()
            }
        }
        .frame(maxWidth: TextSize.of(Self.column)).padding(.horizontal, Metrics.pageInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, Metrics.emptyLift)
        .overlay(alignment: .top) { if !stage.beside { WorkLine(stage: stage) } }
    }

    private var conversation: some View {
        let asks = stage.asks(on: page)
        return VStack(spacing: 0) {
            TalkHead(stage: stage, subject: subject, need: asks.last)
            if !stage.beside { WorkLine(stage: stage) }
            // What waits for the user is in the conversation, so it is never behind the tasks.
            if place.showsTasks, asks.isEmpty, case .goal(let tree) = subject { order(tree) } else { talk(asks) }
            foot.frame(maxWidth: TextSize.of(Self.column)).padding(.horizontal, Metrics.pageInset)
                .padding(.bottom, Metrics.pageInset)
        }
        .onChange(of: page) { isWhole = false }
        .onChange(of: asks.isEmpty) { if !asks.isEmpty { place.showsTasks = false } }
    }

    // MARK: What was said

    private func talk(_ asks: [OverviewNeed]) -> some View {
        let all = lines(asks), lines = isWhole ? all : Array(all.suffix(Self.most)), nows = nows(asks)
        let earlier = subject.chats(app).map(\.id).filter { place.reader.hasEarlier($0, app) }
        return GeometryReader { room in
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.chatWorkGap) {
                    if all.count > lines.count {
                        FoldLine(
                            rest: all.count - lines.count, indent: 0, height: TextSize.of(Metrics.rowSection)
                        ) { isWhole = true }
                    } else if !earlier.isEmpty {
                        Button("Show Earlier") { [place, app] in place.reader.readEarlier(earlier, app) }
                            .buttonStyle(PointerButtonStyle(flush: true)).font(.ui(TextSize.body))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(lines) { TalkMessage(line: $0, stage: stage, tree: tree) }
                    ForEach(nows) { now in
                        TalkFrame(stage: stage, who: now.who, beside: now.beside, chat: now.chat) {
                            TalkNow(words: now.words, color: now.color, since: now.since, go: now.go)
                        }
                    }
                    ForEach(asks) { need in
                        TalkAsk(
                            stage: stage, need: need,
                            isLast: need.id == asks.last?.id && (!need.isNewTasks || isReady(need.since, after: all)),
                            goesOn: nows.isEmpty && need.id == asks.first?.id
                                && lines.last?.who == TalkAsk.who(need, app)
                        )
                        .id(need.id).transition(.opacity)
                    }
                    if case .manager = subject, !app.ideas.isEmpty, app.workbench.overviewChat?.status.isAtWork != true
                    {
                        TalkFrame(stage: stage, who: .manager, hasHead: lines.last?.who != .manager || !asks.isEmpty) {
                            ManagerIdeas(app: app, ideas: app.ideas)
                        }
                        .transition(.opacity)
                    }
                    if let tree, tree.state == .later {
                        kept(tree).environment(\.isMainAsk, isReady(tree.changed ?? tree.made, after: all))
                    }
                }
                .frame(maxWidth: TextSize.of(Self.column), alignment: .leading)
                .padding(.horizontal, Metrics.pageInset).padding(.vertical, Metrics.pageTop)
                .frame(maxWidth: .infinity, minHeight: room.size.height, alignment: .bottom)
            }
            .defaultScrollAnchor(.bottom)
        }
        .id(page)
    }

    private var tree: TaskTree? { if case .goal(let tree) = subject { tree } else { nil } }

    private func lines(_ asks: [OverviewNeed]) -> [TalkLine] {
        let talk = Talk(app: app, reader: place.reader)
        let said: [TalkLine] =
            switch subject {
            case .manager: talk.manager()
            case .goal(let tree): talk.goal(tree)
            case .task(let tree, let task, _):
                talk.task(task, tree, but: asks.contains(where: \.isDraft) ? task.draft?.number : nil)
            case .chat(let chat): talk.chat(chat)
            }
        return Talk.adding(place.sent[page.key] ?? [], to: said)
    }

    /// Whether ↩ starts tasks that came `since`. What the user wrote since may correct them, so they wait until the
    /// manager changed them and is through.
    private func isReady(_ since: Date, after lines: [TalkLine]) -> Bool {
        let wrote = lines.last { $0.who == .user }?.at ?? .distantPast
        return app.workbench.overviewChat?.status.isAtWork != true && since >= wrote
    }

    /// Tasks kept for later, which start from here.
    private func kept(_ tree: TaskTree) -> some View {
        TalkFrame(stage: stage, who: .manager, time: tree.changed) {
            VStack(alignment: .leading, spacing: Metrics.inset) {
                NewTasks(app: app, tree: tree) { [app, place] choice in
                    guard place.answers.stands() else { return }
                    Task { if await NewTasks.tell(choice, of: tree, app) { place.show(.manager) } }
                }
            }
        }
    }

    // MARK: What goes on

    private struct Now: Identifiable {
        var id: String, who: TalkLine.Who, beside: String?, chat: String?
        var words: String, color: Color, since: Date?
        var go: (() -> Void)?
    }

    /// Who is at work now, and what stands still.
    private func nows(_ asks: [OverviewNeed]) -> [Now] {
        let blue = Color(nsColor: .textBlue), manager = app.workbench.overviewChat
        func works(_ chat: Session?, _ who: TalkLine.Who) -> [Now] {
            guard let chat, chat.shownStatus == .working else { return [] }
            return [
                Now(
                    id: "now " + chat.id, who: who, beside: nil, chat: chat.id, words: OverviewWork.does(chat),
                    color: blue, since: chat.since)
            ]
        }
        switch subject {
        case .manager: return works(manager, .manager)
        case .chat(let chat): return works(chat, .agent(chat.agent ?? ""))
        case .goal(let tree):
            let plans = stage.desk.planned.contains(tree.id) ? works(manager, .manager) : []
            return plans + tree.tasks.compactMap { now($0, tree, in: true) }
        case .task(let tree, let task, _):
            return asks.isEmpty ? [now(task, tree, in: false)].compactMap(\.self) : []
        }
    }

    private func now(_ task: TreeTask, _ tree: TaskTree, in goal: Bool) -> Now? {
        let look = TaskLook(task, in: tree, stage), chat = app.chat(of: task)
        guard [.working, .merging, .ready, .drafted, .stuck].contains(task.state) || !goal && task.state == .planned
        else { return nil }
        let isManagers = task.state == .merging || stage.desk.isPassedOn(task, in: tree)
        let words = task.state == .stuck ? look.words + (task.note.map { ": " + $0 } ?? "") : look.words
        let go: (() -> Void)? =
            task.isInLine
            ? { [place] in place.show(.merges) }
            : goal ? { [place] in place.show(.task(tree.id, task.id)) } : nil
        return Now(
            id: "now " + task.id, who: isManagers ? .manager : .agent(task.agent(in: app)),
            beside: goal ? task.title : nil, chat: isManagers ? app.workbench.overviewChat?.id : chat?.id, words: words,
            color: look.color, since: task.state == .working ? chat?.since : nil, go: go)
    }

    // MARK: The tasks, and the field

    private func order(_ tree: TaskTree) -> some View {
        ScrollView {
            TaskOrder(tasks: tree.tasks.filter { $0.state != .dropped }, app: app) {
                TaskLook($0, in: tree, stage)
            } click: { [place] in
                place.show(.task(tree.id, $0.id))
            }
            .frame(maxWidth: TextSize.of(Self.column)).padding(Metrics.pageInset).frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var foot: some View {
        if let field { TalkField(app: app, field: field, place: place, page: page, hint: page.hint(app)) }
    }
}

extension OverviewNeed {
    var isDraft: Bool { if case .draft = self { true } else { false } }
}

/// The way from another conversation back to the one with the manager.
struct WayBack: View {
    let back: () -> Void
    var body: some View {
        Button(action: back) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gapTight) {
                Image(systemName: "chevron.left").font(.symbol(Metrics.iconSmall)).accessibilityHidden(true)
                Text("Manager")
            }
            .font(.ui(TextSize.reading))
        }
        .buttonStyle(PointerButtonStyle(flush: true)).fixedSize().help(String(localized: "Back"))
    }
}

/// The conversation's name, where it is, and the one thing to do about all of it.
private struct TalkHead: View {
    let stage: Stage, subject: TalkSubject, need: OverviewNeed?
    private var app: AppModel { stage.app }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
            if stage.place.page != .manager { WayBack(back: stage.back).padding(.trailing, Metrics.gapWide) }
            Text(verbatim: name).font(.ui(TextSize.talk, weight: .semibold)).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: about).font(.ui(TextSize.reading)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: Metrics.gapWide)
            way.buttonStyle(PointerButtonStyle()).font(.ui(TextSize.reading)).fixedSize()
        }
        .padding(.horizontal, Metrics.pageInset).frame(height: TextSize.of(TalkPage.head))
    }

    private var name: String {
        switch subject {
        case .manager: String(localized: "Manager")
        case .goal(let tree): tree.name
        case .task(_, let task, _): task.title
        case .chat(let chat): chat.displayTitle
        }
    }
    private var about: String {
        switch subject {
        case .manager:
            ManagerPause.isPaused(app) ? String(localized: "Paused. What runs finishes, nothing new starts.") : ""
        case .goal(let tree):
            [stage.project(tree), Self.far(tree, dollars: stage.dollars(tree))].compactMap(\.self)
                .joined(separator: ", ")
        case .task(let tree, let task, _):
            [app.repo(tree.project(of: task))?.name, task.number.map { "#\(String($0))" }].compactMap(\.self)
                .joined(separator: ", ")
        case .chat(let chat): stage.model.project(of: chat.id) ?? ""
        }
    }
    /// "1 of 5 done", with what it cost where the API is paid for it.
    static func far(_ tree: TaskTree, dollars: Double) -> String? {
        let tasks = tree.tasks.filter { $0.state != .dropped }
        guard tree.isStarted else { return nil }
        let done = String(localized: "\(tasks.count { $0.state == .merged }) of \(tasks.count) done")
        return dollars > 0 ? done + ", " + OverviewSpent.money(dollars) : done
    }

    @ViewBuilder private var way: some View {
        if let need {
            Button("Not Now") { stage.putOff(need) }
        } else {
            switch subject {
            case .manager: ManagerPause(app: app)
            case .goal(let tree):
                if tree.tasks.contains(where: { $0.state != .dropped }) {
                    Button(stage.place.showsTasks ? String(localized: "Conversation") : String(localized: "Tasks")) {
                        [place = stage.place] in place.showsTasks.toggle()
                    }
                }
            case .task(let tree, let task, _): pull(task.number, in: tree.project(of: task))
            case .chat(let chat): pull(chat.follow?.number, in: app.worktree(chat.worktreeId)?.repoId)
            }
        }
    }
    @ViewBuilder private func pull(_ number: Int?, in repo: String?) -> some View {
        if let number, let repo {
            Button("Open Pull Request") { [app] in
                app.workbench.open(TabURI.pullRequest(repo: repo, number: number), project: repo)
            }
        }
    }
}

/// Where the page's words are typed: the same field on every page, so it keeps the keyboard, with what was begun on
/// each.
private struct TalkField: View {
    let app: AppModel, field: OverviewField, place: OverviewPlace, page: OverviewPlace.Page, hint: String
    private var begun: Said { place.drafts[page.key]?.said ?? Said() }

    var body: some View {
        NewGoal(field: field) {
            if page == .manager { OverviewMenu.Button(app: app) { [place] in place.show($0) } }
        }
        .onChange(of: page, initial: true) { field.take(begun, on: page) }
        .onChange(of: hint, initial: true) { field.hint = hint }
        .onChange(of: begun) { if field.said != begun { field.said = begun } }
    }
}
