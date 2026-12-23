import Core
import Foundation

/// What the sidebar lists, decided without a window: projects, their screens, and the chats on each screen. A project
/// with one screen (`mainWorkspace`) lists its chats right under its name; once it has more, its own screen gets a row
/// too, so every chat sits under the screen it is on. A screen with a single chat is that chat's row (`alone`), so one
/// thing doesn't take two. Code is never a row of its own: a branch a chat made for itself
/// is a mark on that chat (`branch`), and a screen on a branch carries its marks on its own row. A folded project hides
/// its chats and keeps its screens, each with its chats' logos (`hidden`). An agent's children show on its row, not
/// on rows of their own. What needs you is in the line over the list (`Inbox`).
public struct SidebarItem: Equatable, Sendable {
    /// `host` is a machine's heading, with its projects after it. They aren't under it, because they keep their place
    /// in the outline. Once any project is on a server, every machine has one: this Mac's is `host("")`, over its
    /// projects, the older ones, the parked chats and No Project, then each server's over its own. `parked` is the
    /// heading over agents put out of the way, which are its children.
    /// `files` is the row that folds a screen's open files (by the screen's id), and `file` one of them (the screen's
    /// id, the tab's URI). `pages` folds its open web pages the same way, and `page` is one of them (the screen's id,
    /// the tab's id, because a page's address changes as you browse). `older` is the row near the end of the list that
    /// folds the projects not opened lately (`SidebarTree.recent`): it holds their ids, and when it's open they follow
    /// it as rows of their own. `screen` is a screen that belongs to no project, by its page's URI (Agents Overview):
    /// the sidebar puts it over everything the tree lists.
    public enum Kind: Equatable, Sendable {
        case project(String), workspace(String), agent(String), host(String), parked, files(String),
            file(String, String), pages(String), page(String, String), older, screen(String)
    }
    public var kind: Kind
    public var children: [SidebarItem] = []
    /// On the `older` row, the projects it folds, by id.
    public var older: [String] = []
    /// On a project, its own screen, which the project's row stands for, with that screen's agents right under the
    /// name. On a chat, the group it is alone in, which its row stands for.
    public var workspace: String?
    /// On a group, the chat that made it (`Worktree.madeBy`, a branch for its helpers), when the group stands right
    /// under that chat's row, a step further in, rather than among the project's groups.
    public var under: String?
    /// On a chat, the branch of its own its row marks: the group it made that holds no chats of its own, or else the
    /// worktree its agent works in that is no group of Kelp's (`Session.branchKey`).
    public var branch: String?
    /// On a row of a folded project, the chats it holds that the fold hides (agents' ids), shown as their logos.
    public var hidden: [String] = []
}

public struct SidebarTree {
    public var projects: [Repo]
    /// Every workspace in display order (archived ones are skipped here).
    public var workspaces: [Worktree]
    public var sessions: [Session]
    /// Whether projects with live agents come first. Each part keeps the order people gave it (Settings › Project
    /// order).
    public var activeFirst = false
    /// The host each remote project is on, by project id. Remote projects come after this Mac's, each host's projects
    /// together under its header, where its first project stood. With any, this Mac's part gets a header too.
    public var hosts: [String: String] = [:]
    /// Hosts whose projects are folded away, so only the header shows; "" is this Mac.
    public var folded: Set<String> = []
    /// The project that stays last whatever the order (No Project: chats outside any project).
    public var pinnedLast: String?
    /// Parked agents, which leave their projects and show under a "Parked" heading over the pinned row.
    public var parked: Set<String> = []
    /// Folded projects (by id): their screens stay, their chats show only as logos.
    public var foldedProjects: Set<String> = []
    /// Groups with tabs open, which keep a row even with no chats (a terminal, a file, a diff).
    public var withTabs: Set<String> = []
    /// The files open in tabs on each screen, by the screen's id, as their tabs' URIs in tab order. They follow the
    /// screen's chats, under one row that folds them.
    public var openFiles: [String: [String]] = [:]
    /// The web pages open in tabs on each screen, by the screen's id, as their tabs' ids in tab order. They follow its
    /// files, under a row of their own.
    public var openPages: [String: [String]] = [:]
    /// The projects opened lately, by id, when the list shows only those (Settings › Sidebar › Projects: Recent). A
    /// project of this Mac with nothing in it (no screen with a row, no chat) that isn't one of them folds into one
    /// row, `older`, after the others and before the parked chats and No Project. nil lists every project.
    public var recent: Set<String>?
    /// Whether the `older` row is open, listing the projects it folds after it.
    public var olderOpen = false

    public init(projects: [Repo], workspaces: [Worktree], sessions: [Session]) {
        self.projects = projects
        self.workspaces = workspaces
        self.sessions = sessions
    }

    public func build() -> [SidebarItem] {
        // Only agents get rows, because terminals are tabs, not something to keep an eye on. An agent on another
        // screen keeps a row there, because it's what that screen holds. Grouped by workspace once, not per workspace.
        let agentsAt = Dictionary(
            grouping: sessions.filter { $0.status != .exited && !$0.isTerminal && !parked.contains($0.id) },
            by: \.worktreeId)
        func workspace(_ worktree: Worktree) -> SidebarItem {
            let agents = agentsAt[worktree.id] ?? [], ids = Set(agents.map(\.id))
            let rows = agents.filter { agent in agent.parent.map { !ids.contains($0) } ?? true }
            // One row that folds what's open, or none when nothing is.
            func fold(_ kind: SidebarItem.Kind, _ rows: [SidebarItem.Kind]) -> [SidebarItem] {
                rows.isEmpty ? [] : [SidebarItem(kind: kind, children: rows.map { .init(kind: $0) })]
            }
            return SidebarItem(
                kind: .workspace(worktree.id),
                children: rows.map { chat in
                    var row = SidebarItem(kind: .agent(chat.id))
                    row.branch = ownBranch(chat)
                    return row
                }
                    + fold(.files(worktree.id), (openFiles[worktree.id] ?? []).map { .file(worktree.id, $0) })
                    + fold(.pages(worktree.id), (openPages[worktree.id] ?? []).map { .page(worktree.id, $0) }))
        }
        let live = workspaces.filter { !$0.archived }
        let groupAt = Set(live.map(\.path))
        // A worktree the agent's CLI made (`Session.branchFolder`); one that is a group of Kelp's has that group's row.
        func ownBranch(_ chat: Session) -> String? {
            chat.branchFolder.flatMap { groupAt.contains($0) ? nil : chat.branchKey }
        }
        let listed = projects.map { r -> SidebarItem in
            let own = mainWorkspace(of: r, among: live)
            var chats = own.map(workspace)?.children ?? []
            // A group that an agent made stands under that agent's chat, but only for a chat on the project's own
            // screen. A group can't hold a group, so a group made from inside a group stays among the project's groups.
            // One on a folder of its own that holds no chats and no tabs is that chat's own branch: a mark on its row,
            // not a row. A chat has one such mark; another one like it keeps its row under the chat.
            let makers = Set(chats.compactMap { if case .agent(let id) = $0.kind { id } else { nil } })
            var made: [String: [SidebarItem]] = [:], branches: [String: String] = [:], screens: [SidebarItem] = []
            for group in live where group.repoId == r.id && group.id != own?.id {
                var item = workspace(group)
                guard let by = Self.maker(group).flatMap({ makers.contains($0) ? $0 : nil }) else {
                    screens.append(item)
                    continue
                }
                if item.children.isEmpty, group.path != r.path, !withTabs.contains(group.id), branches[by] == nil {
                    branches[by] = group.id
                } else {
                    item.under = by
                    made[by, default: []].append(item)
                }
            }
            chats = chats.map { chat in
                var marked = chat
                if case .agent(let id) = chat.kind { marked.branch = branches[id] ?? chat.branch }
                return marked
            }
            let rows = chats.flatMap { chat -> [SidebarItem] in
                guard case .agent(let id) = chat.kind else { return [chat] }
                return [chat] + (made[id] ?? [])
            }
            var project = SidebarItem(kind: .project(r.id), workspace: own?.id)
            if let own, !screens.isEmpty {
                project.children = [SidebarItem(kind: .workspace(own.id), children: rows)] + screens
            } else {
                project.children = rows + screens
            }
            guard foldedProjects.contains(r.id) else {
                project.children = project.children.flatMap { Self.alone($0, own: own?.id) }
                return project
            }
            // Folded: a project whose chats are all on one screen is its row alone; otherwise each screen keeps a row.
            if own != nil, screens.isEmpty {
                project.hidden = Self.chats(in: project.children)
                project.children = []
            } else {
                project.children = project.children.map { screen in
                    var row = screen
                    row.hidden = Self.chats(in: screen.children)
                    row.children = []
                    return row
                }
            }
            return project
        }
        func busy(_ sidebarItem: SidebarItem) -> Bool {
            !sidebarItem.hidden.isEmpty
                || sidebarItem.children.contains { if case .agent = $0.kind { true } else { busy($0) } }
        }
        func isPinned(_ sidebarItem: SidebarItem) -> Bool {
            pinnedLast != nil && sidebarItem.kind == .project(pinnedLast ?? "")
        }
        func kept(_ item: SidebarItem) -> Bool {
            guard let recent, case .project(let id) = item.kind else { return true }
            return !item.children.isEmpty || !item.hidden.isEmpty || isPinned(item) || hosts[id] != nil
                || recent.contains(id)
        }
        let shown = listed.filter(kept), old = listed.filter { !kept($0) }
        let all = activeFirst ? shown.filter(busy) + shown.filter { !busy($0) } : shown
        let away = sessions.filter { parked.contains($0.id) && $0.status != .exited }.map {
            SidebarItem(kind: .agent($0.id))
        }
        var folder = SidebarItem(kind: .older)
        folder.older = old.compactMap { if case .project(let id) = $0.kind { id } else { nil } }
        let older = old.isEmpty ? [] : [folder] + (olderOpen ? old : [])
        let remote = all.filter { host($0) != nil }
        let here =
            all.filter { host($0) == nil && !isPinned($0) } + older
            + (away.isEmpty ? [] : [SidebarItem(kind: .parked, children: away)]) + all.filter(isPinned)
        return remote.isEmpty ? here : section("", here) + servers(remote)
    }

    /// The rows of a screen in an open project: its own over its chats, or for a screen with a single chat that chat's
    /// row in its place, with the screen's open files and pages under it. The project's row stands for its own screen
    /// then, as in a project with no other (`own`), and the groups the chat made follow it there.
    private static func alone(_ screen: SidebarItem, own: String?) -> [SidebarItem] {
        guard case .workspace(let id) = screen.kind else { return [screen] }
        let isAgent = { (item: SidebarItem) in if case .agent = item.kind { true } else { false } }
        guard var chat = screen.children.first, isAgent(chat), !screen.children.dropFirst().contains(where: isAgent)
        else { return [screen] }
        let made = screen.children.dropFirst().filter { $0.under != nil }
        chat.children = screen.children.dropFirst().filter { $0.under == nil }
        if id != own { chat.workspace = id }
        chat.under = screen.under
        return [chat] + made
    }

    private func host(_ item: SidebarItem) -> String? {
        if case .project(let id) = item.kind { hosts[id] } else { nil }
    }
    /// A machine's heading over its rows, or the heading alone while it's folded, holding its chats (`hidden`) for
    /// their logos; nothing for a machine with no rows.
    private func section(_ host: String, _ rows: [SidebarItem]) -> [SidebarItem] {
        guard !rows.isEmpty else { return [] }
        var heading = SidebarItem(kind: .host(host))
        guard folded.contains(host) else { return [heading] + rows }
        // A folded project's chats, and a folded screen's, are its `hidden`; the rest are rows.
        heading.hidden = rows.flatMap { Self.chats(in: [$0]) + $0.hidden + $0.children.flatMap(\.hidden) }
        return [heading]
    }

    /// The agents in `items` and under them, in order.
    static func chats(in items: [SidebarItem]) -> [String] {
        items.flatMap { item -> [String] in
            if case .agent(let id) = item.kind { [id] + chats(in: item.children) } else { chats(in: item.children) }
        }
    }

    /// The session that made a workspace: the agent itself, or the terminal an agent was typed into (`typed:<id>`).
    public static func maker(_ worktree: Worktree) -> String? {
        worktree.madeBy.map { $0.hasPrefix("typed:") ? String($0.dropFirst(6)) : $0 }
    }

    /// Each server's heading and its projects, in the order their first projects stand.
    private func servers(_ listed: [SidebarItem]) -> [SidebarItem] {
        var order: [String] = []
        for h in listed.compactMap(host) where !order.contains(h) { order.append(h) }
        return order.flatMap { h in section(h, listed.filter { host($0) == h }) }
    }
}

/// The agents that the line over the list shows, most urgent first. The agent on screen is left out, because you see it
/// already. An agent shows only once it has needed you for `settle` seconds (since its `statusAt`), so one that asks or
/// stops and goes on by itself a moment later never shows up at all.
public struct Inbox: Sendable {
    /// Sessions waiting on you, in the order to visit them (see `AttentionQueue`).
    public var queue: [Session]
    public var viewing: Set<String> = []
    public var settle: TimeInterval = 5
    public var now = Date()
    public init(queue: [Session]) { self.queue = queue }

    public var shown: [Session] { queue.filter { !viewing.contains($0.id) && since($0) + settle <= now } }
    /// The agents the count says need you. This includes the agent on screen, as long as it asks (its row still says
    /// so).
    public var counted: [Session] { queue.filter { since($0) + settle <= now } }
    /// When the next agent held back by `settle` is due, which is when to look again.
    public var settlesAt: Date? {
        queue.filter { !viewing.contains($0.id) }.map { since($0) + settle }.filter { $0 > now }.min()
    }
    private func since(_ session: Session) -> Date { session.statusAt ?? session.createdAt }
}
