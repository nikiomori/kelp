import AppKit
import Core
import DesignKit
import KelpKit
import QuickLookThumbnailing
import SwiftUI
import WorkbenchKit

/// The page itself (`TaskPeek`). A task's: its title, its facts (Status, Group, Done when, From, Chats), the button
/// that starts an agent on it, its notes, its steps, its files and its chats. A group's: its title, how its tasks
/// stand, who made it, its notes, its tasks and its files. It follows the model, so a tick or a new file shows at once.
struct TaskPageView: View {
    let model: TasksModel
    let target: TaskPeek.Target
    /// Says where the task is, for the bar over the page.
    let place: (String) -> Void
    let open: (TaskPeek.Target) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.blockGap) {
                switch target {
                case .task(let id):
                    if let row = TaskPeek.row(model, id) { TaskSheet(model: model, row: row, open: open) } else { gone }
                case .group(let path):
                    if let group = TaskPeek.group(model, path) {
                        GroupSheet(model: model, page: group.page, rows: group.rows, open: open)
                    } else {
                        gone
                    }
                }
            }
            .frame(maxWidth: Metrics.pageColumn, alignment: .leading)
            .padding(.horizontal, Metrics.pageInset)
            .padding(.vertical, Metrics.pageTop)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { place(where_) }
        .onChange(of: where_) { place($1) }
    }

    /// The project and the group or the list's heading the task is under.
    private var where_: String {
        switch target {
        case .task(let id):
            guard let row = TaskPeek.row(model, id) else { return "" }
            return [model.projectName(row.repo), row.place].joined(separator: " › ")
        case .group(let path):
            guard let group = TaskPeek.group(model, path), let repo = group.rows.first?.repo else { return "" }
            return model.projectName(repo)
        }
    }

    private var gone: some View {
        Text(String(localized: "This task is no longer on its page."))
            .font(.ui(TextSize.body)).foregroundStyle(.secondary)
    }
}

/// A task's page.
private struct TaskSheet: View {
    let model: TasksModel, row: TaskRow
    let open: (TaskPeek.Target) -> Void
    var app: AppModel { model.app }

    var body: some View {
        let pages = app.latest(TasksEvent.self, row.repo)?.pages ?? []
        let grown = row.grown(in: pages)
        let status = row.status(inPR: model.inPR(row))
        let chats = (row.task.chats ?? []).compactMap(app.session)
        Text(row.task.title).font(.ui(TextSize.title, weight: .semibold)).textSelection(.enabled)
        Grid(alignment: .leading, horizontalSpacing: Metrics.inset, verticalSpacing: Metrics.gap) {
            fact(String(localized: "Status")) {
                Text(status.word).foregroundStyle(
                    status.needsYou ? Color.textOrange : status == .failed ? Color(nsColor: .textRed) : .primary)
            }
            if row.page.group == true {
                fact(String(localized: "Group")) {
                    Button(row.page.title) { open(.group(row.page.path)) }.buttonStyle(.kelpLink)
                }
            }
            if let goal = grown?.goal { fact(String(localized: "Done when")) { Text(goal).textSelection(.enabled) } }
            if let ref = row.task.issueRef { fact(String(localized: "From")) { Text(ref) } }
            fact(String(localized: "Chats")) {
                Text(chats.isEmpty ? String(localized: "none yet") : chats.map(\.displayTitle).joined(separator: ", "))
                    .foregroundStyle(chats.isEmpty ? .secondary : .primary)
            }
        }
        if row.task.state == .open, row.task.proposed != true { DoButton(app: app, row: row, chats: chats) }
        if let notes = grown?.notes {
            Text(notes).font(.ui(TextSize.body)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        let steps = model.rows.filter { $0.page.path == grown?.path }
        if !steps.isEmpty {
            Section {
                ForEach(steps, id: \.id) { StepRow(app: app, row: $0) }
            } header: {
                heading(String(localized: "Steps"))
            }
        }
        FilesBlock(model: model, target: .task(row.id), paths: grown?.filePaths ?? [])
        if !chats.isEmpty {
            Section {
                ForEach(chats, id: \.id) { ChatRow(model: model, chat: $0) }
            } header: {
                heading(String(localized: "Chats"))
            }
        }
    }
}

/// A group's page: how its tasks stand, who made it, its notes, its tasks and its files.
private struct GroupSheet: View {
    let model: TasksModel, page: TaskPage, rows: [TaskRow]
    let open: (TaskPeek.Target) -> Void
    var app: AppModel { model.app }

    var body: some View {
        Text(page.title).font(.ui(TextSize.title, weight: .semibold)).textSelection(.enabled)
        let done = rows.count { $0.task.state == .done }, asks = rows.count { $0.work == .asks }
        Grid(alignment: .leading, horizontalSpacing: Metrics.inset, verticalSpacing: Metrics.gap) {
            fact(String(localized: "Tasks")) {
                let parts = [
                    rows.count.formatted(), done > 0 ? String(localized: "\(done) done") : nil,
                    asks > 0 ? String(localized: "\(asks) asks you") : nil
                ]
                Text(parts.compactMap { $0 }.joined(separator: " · "))
            }
            if let chat = page.chat.flatMap(app.session) {
                fact(String(localized: "Made by")) {
                    let agent = chat.agent.map { app.catalog.name($0) } ?? String(localized: "An agent")
                    Button(String(localized: "\(agent), chat “\(chat.displayTitle)”")) {
                        app.workbench.open(TabURI.session(chat.id))
                    }
                    .buttonStyle(.kelpLink)
                }
            }
        }
        if let notes = page.notes {
            Text(notes).font(.ui(TextSize.body)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        Section {
            ForEach(rows.filter { $0.task.depth == 0 }, id: \.id) { row in
                HStack(spacing: Metrics.gap) {
                    TaskBox(app: app, row: row)
                    Button(row.task.title) { open(.task(row.id)) }.buttonStyle(.plain).lineLimit(1)
                    Spacer()
                    let status = row.status(inPR: model.inPR(row))
                    Text(status.word).font(.ui(TextSize.caption))
                        .foregroundStyle(status.needsYou ? Color.textOrange : .secondary)
                }
                .font(.ui(TextSize.row))
            }
        } header: {
            heading(String(localized: "Tasks"))
        }
        FilesBlock(model: model, target: .group(page.path), paths: page.filePaths)
    }
}

/// "▶ Do with Claude Code ▾": the last agent, with the others, planning first, or a new branch in its menu. While an
/// agent works on the task, it opens that chat instead.
private struct DoButton: View {
    let app: AppModel, row: TaskRow, chats: [Session]

    var body: some View {
        if let live = chats.first(where: { $0.status == .working || $0.status == .waiting || $0.status == .paused }) {
            Button(String(localized: "Open Chat")) { app.workbench.open(TabURI.session(live.id)) }
        } else {
            let last = TaskActions.lastAgent(app)
            Menu {
                ForEach(app.catalog.installed.filter { Session.isAgent($0.id) && $0.id != last }, id: \.id) { agent in
                    Button(String(localized: "Do with \(agent.name)")) { TaskActions.run(app, row, agent: agent.id) }
                }
                if app.catalog.installed.contains(where: { $0.id == Session.claudeAgent }) {
                    Divider()
                    Button(String(localized: "Plan with \(app.catalog.name(Session.claudeAgent)) First")) {
                        TaskActions.run(app, row, agent: Session.claudeAgent, plan: true)
                    }
                }
                Button(String(localized: "In a New Branch…")) { TaskActions.runInBranch(app, row) }
            } label: {
                Label(String(localized: "Do with \(app.catalog.name(last))"), systemImage: "play.fill")
            } primaryAction: {
                TaskActions.run(app, row, agent: last)
            }
            .menuStyle(.button)
            .buttonStyle(.borderedProminent)
            .fixedSize()
            .pointerMenu()
        }
    }
}

/// A step under the task: its box, its words, and ▶ under the pointer, which starts the last agent on that step.
private struct StepRow: View {
    let app: AppModel, row: TaskRow
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Metrics.gap) {
            TaskBox(app: app, row: row)
            Text(row.task.title).foregroundStyle(row.task.state == .open ? .primary : .secondary).lineLimit(1)
            if hovering, row.task.state == .open, row.work == .none {
                Button {
                    TaskActions.run(app, row)
                } label: {
                    Image(systemName: "play.fill")
                }
                .buttonStyle(.borderless)
                .help(String(localized: "Do with \(app.catalog.name(TaskActions.lastAgent(app)))"))
            }
            Spacer()
        }
        .font(.ui(TextSize.row))
        .onHover { hovering = $0 }
    }
}

/// A task's box: done, or open again; a proposal's takes it.
private struct TaskBox: View {
    let app: AppModel, row: TaskRow
    var body: some View {
        Toggle(
            "",
            isOn: Binding(get: { row.task.state == .done }, set: { _ in TaskActions.toggle(app, row) })
        )
        .toggleStyle(.checkbox)
        .labelsHidden()
        .opacity(row.task.proposed == true ? Metrics.unavailable : 1)
    }
}

/// A chat started on the task: its agent's logo with its mark, its title, its branch and its pull request.
private struct ChatRow: View {
    let model: TasksModel, chat: Session
    var body: some View {
        let app = model.app, branch = app.worktree(chat.worktreeId)?.branch
        let pr = (app.latest(PRsEvent.self, app.worktree(chat.worktreeId)?.repoId ?? "")?.prs ?? [])
            .first { $0.headRefName == branch }
        Button {
            app.workbench.open(TabURI.session(chat.id))
        } label: {
            HStack(spacing: Metrics.gap) {
                if let icon = app.catalog.icon(chat.agent, size: Metrics.iconSmall) { Image(nsImage: icon) }
                Mark(chat: chat).fixedSize()
                Text(chat.displayTitle).lineLimit(1)
                Spacer()
                Text([branch, pr.map { "#\($0.number)" }].compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(.secondary)
            }
            .font(.ui(TextSize.row))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The chat's mark, as its row in the sidebar draws it.
private struct Mark: NSViewRepresentable {
    let chat: Session
    func makeNSView(context: Context) -> StatusMark { StatusMark(.row) }
    func updateNSView(_ mark: StatusMark, context: Context) {
        mark.status = chat.status
        mark.follow(chat)
    }
}

/// The files kept with the task: a picture as its thumbnail, another file as its icon, then where more go. A double
/// click opens one; its menu shows it in Finder or moves it to the Trash. Files dropped on the tiles are kept too.
private struct FilesBlock: View {
    let model: TasksModel, target: TaskPeek.Target, paths: [String]
    @State private var dropping = false

    var body: some View {
        Section {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: Metrics.tileFile), spacing: Metrics.gapWide, alignment: .top)],
                alignment: .leading, spacing: Metrics.gapWide
            ) {
                ForEach(paths, id: \.self) { FileTile(app: model.app, path: $0) }
                VStack(spacing: Metrics.gapTight) {
                    Image(systemName: "plus").font(.symbol())
                    Text(String(localized: "Drop or ⌘V")).font(.ui(TextSize.caption))
                }
                .foregroundStyle(.secondary)
                .frame(width: Metrics.tileFile, height: Metrics.tileFile)
                .overlay(
                    RoundedRectangle(cornerRadius: Metrics.radiusMD)
                        .strokeBorder(
                            dropping ? Color.accentColor : Color.secondary, style: StrokeStyle(dash: Metrics.dash))
                )
            }
        } header: {
            heading(String(localized: "Files"))
        }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            Task { @MainActor in
                var paths: [String] = []
                for provider in providers {
                    // A file the drop no longer holds is left out.
                    guard let data = await Self.load(provider) else { continue }
                    URL(dataRepresentation: data, relativeTo: nil).map { paths.append($0.path) }
                }
                TaskPeek.attach(model, target, paths)
            }
            return true
        }
    }
}

extension FilesBlock {
    static func load(_ provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { done in
            _ = provider.loadDataRepresentation(for: .fileURL) { data, _ in done.resume(returning: data) }
        }
    }
}

/// One file: its picture or icon, its name under it. It opens in a tab of Kelp's, as a project's file does.
private struct FileTile: View {
    let app: AppModel, path: String
    @State private var picture: NSImage?

    var body: some View {
        VStack(spacing: Metrics.gapTight) {
            Image(nsImage: picture ?? NSWorkspace.shared.icon(forFile: path))
                .resizable().aspectRatio(contentMode: .fit)
                .frame(width: Metrics.tileFile, height: Metrics.tileFile)
                .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusMD))
            Text(URL(fileURLWithPath: path).lastPathComponent).font(.ui(TextSize.caption)).lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(width: Metrics.tileFile)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { app.workbench.open(TabURI.file(path)) }
        .contextMenu {
            Button(String(localized: "Open")) { app.workbench.open(TabURI.file(path)) }
            Button(String(localized: "Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
            Divider()
            Button(String(localized: "Move to Trash")) { Task { await app.call(FilesTrash(paths: [path])) } }
        }
        .help(path)
        .task(id: path) { picture = await Self.thumbnail(path) }
    }

    private static func thumbnail(_ path: String) async -> NSImage? {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(
            fileAt: URL(fileURLWithPath: path), size: CGSize(width: Metrics.tileFile, height: Metrics.tileFile),
            scale: scale, representationTypes: .thumbnail)
        // A file Quick Look draws no picture of shows its icon.
        return await withCheckedContinuation { done in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { picture, _ in
                done.resume(returning: picture?.nsImage)
            }
        }
    }
}

/// A fact's row: its name in grey, its value beside it.
@MainActor
private func fact(_ name: String, @ViewBuilder _ value: () -> some View) -> some View {
    GridRow {
        Text(name).foregroundStyle(.secondary)
        value()
    }
    .font(.ui(TextSize.row))
}

/// A part of the page's title, as a page's sections are titled.
@MainActor
private func heading(_ title: String) -> some View {
    Text(title).font(.ui(TextSize.heading, weight: .semibold)).padding(.bottom, Metrics.gapTight)
}
