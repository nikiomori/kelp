// What the pages that agents drive show outside their tabs (`AgentPages`): a mark on the agent's row, the look of the
// tab, the agent's card, and a subagent's last step. This file also adds the choice on the project menu of whether new
// chats get the browser skill.
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

@MainActor
enum BrowserMarks {
    /// Returns the browser mark on an agent's row. It is lit in the agent's colour for a while after the agent acted on
    /// a page, grey while the page is only open or the user has it, and orange while it asks the user. There is no mark
    /// without a page. A click on the mark brings the page up. The dots of the agent's subagents that acted on a page
    /// lately are lit.
    static func row(_ row: SidebarItem.Kind, _ app: AppModel) -> [RowMark] {
        guard case .agent(let sid) = row else { return [] }
        let pages = AgentPages.of(app), own = pages.of(session: sid)
        guard let mark = pages.mark(for: sid), let first = own.first else { return [] }
        let lit = mark.holder == .agent ? mark.color : nil, title = first.page.title
        let tip: String, tint: NSColor
        switch mark.holder {
        case .user: (tip, tint) = (String(localized: "You have its page: \(title)"), .secondaryLabelColor)
        case .away(let site):
            (tip, tint) = (String(localized: "Its page went on to \(site): give it this site too?"), .textOrange)
        case .asked: (tip, tint) = (String(localized: "It asks you on its page: \(title)"), .textOrange)
        case .agent where lit == nil:
            // The user's own colour on a page with their login, as the person on the page's tab.
            let login = first.page.login.map { String(localized: "Its page, with your login on \($0): \(title)") }
            tip = login ?? String(localized: "Its page: \(title)")
            tint = login == nil ? .secondaryLabelColor : .systemBlue   // as the tab's person, whatever the accent
        case .agent: (tip, tint) = (String(localized: "Working in its page: \(title)"), lit ?? .secondaryLabelColor)
        }
        return [
            RowMark(
                .button, symbol: "safari", tint: tint,
                glow: lit, tip: tip, lights: pages.litSubagents(of: sid), lightColor: first.page.color
            ) { pages.show(first.id) }
        ]
    }

    /// Returns the page tabs in `workspace` that an agent drives, each with the agent's session, and with a glow in the
    /// agent's colour while it acts there.
    static func driven(_ workspace: String, _ app: AppModel) -> [String: (session: String, glow: NSColor?, login: Bool)]
    {
        let pages = AgentPages.of(app)
        let here = pages.pages.values.filter { $0.workspace == workspace }
        return Dictionary(here.map { ($0.tab, ($0.session, pages.glow(tab: $0.tab), $0.login != nil)) }) { first, _ in
            first
        }
    }

    /// Returns the browser part of an agent's card: whether the agent's chats get the browser skill, and the page it
    /// drives.
    static func card(_ session: Session, _ app: AppModel, close: @escaping @MainActor () -> Void) -> AnyView? {
        let skill = session.browser.map { String(localized: "Browser \(BrowserSkillWords.line($0))") }
        guard skill != nil || !AgentPages.of(app).of(session: session.id).isEmpty else { return nil }
        return AnyView(
            VStack(alignment: .leading, spacing: 6) {
                if let skill {
                    Text(skill).font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                AgentPageCard(app: app, session: session.id, close: close)
            })
    }

    /// The lines over a chat for the pages the user gave it, one for each, once it has them.
    static func given(to session: String, _ app: AppModel) -> [ChatLine] {
        let pages = AgentPages.of(app)
        // By id, so a line stays where it is whichever page acted last.
        return pages.of(session: session).sorted { $0.id < $1.id }.compactMap { id, _ in
            guard let tab = pages.handle(id), let grant = tab.giving.grant, !tab.giving.signingIn else { return nil }
            let sites = grant.sites.formatted(.list(type: .and))
            return ChatLine(
                id: id, symbol: "safari", words: String(localized: "Has \(sites)"), name: sites,
                tip: String(localized: "Show the page"),
                end: (String(localized: "Take Back"), String(localized: "The page is only yours again")),
                onOpen: { pages.show(id) }, onEnd: { [weak tab] in tab?.takeBack() })
        }
    }

    /// Describes in words what a subagent's last `kelp browser` command did on its page.
    static func step(_ session: String, _ subagent: String, _ command: String, _ app: AppModel) -> String? {
        let pages = AgentPages.of(app).of(session: session)
        guard command.contains("kelp browser"), let done = pages.first(where: { $0.page.subagent == subagent })?.page
        else { return nil }
        guard let done = done.steps.last else { return nil }
        return String(localized: "Browser · \(done.text)")
    }

    /// Adds the menu that sets whether new chats in a project get Kelp's browser skill. They follow Settings (the
    /// daemon says why, a moment after the menu opens), or get it always or never in this project.
    static func menu(_ row: SidebarItem.Kind, _ menu: NSMenu, _ app: AppModel) {
        guard case .project(let id) = row, let worktree = app.gitFolder(project: id),
            RemoteHost.of(worktree.path) == nil
        else { return }
        let key = BrowserSkill.choiceKey(id), own = app.uiState[key]?.string.flatMap(BrowserSkill.Choice.init)
        let list = NSMenu()
        list.add(String(localized: "Automatic")) { app.uiState[key] = nil }.state = own == nil ? .on : .off
        for (choice, title) in [(BrowserSkill.Choice.on, String(localized: "On")), (.off, String(localized: "Off"))] {
            list.add(title) { app.uiState[key] = .string(choice.rawValue) }.state = own == choice ? .on : .off
        }
        list.addItem(.separator())
        let why = list.addItem(
            withTitle: String(localized: "For new chats in this project"), action: nil, keyEquivalent: "")
        why.isEnabled = false
        Task {
            guard let skill = await app.quiet(SkillsBrowser(worktreeId: worktree.id)) else { return }
            why.title = String(localized: "New chats: browser \(BrowserSkillWords.line(skill.line))")
        }
        menu.add(String(localized: "Browser for Agents"), submenu: list)
        menu.addItem(.separator())
    }
}

/// Says whether a chat gets the browser skill and why ("on · Vite in package.json", from `BrowserSkill.line`), in the
/// app's language. A known reason is put in the app's words, and the web app found is shown as it is.
enum BrowserSkillWords {
    static func line(_ daemonLine: String) -> String {
        guard let skill = BrowserSkill.parse(daemonLine) else { return daemonLine }
        return (skill.on ? String(localized: "on") : String(localized: "off")) + " · "
            + (skill.reason.map(words) ?? skill.why)
    }

    static func words(_ reason: BrowserSkill.Reason) -> String {
        switch reason {
        case .project: String(localized: "set for this project")
        case .always: String(localized: "Always, in Settings")
        case .never: String(localized: "Never, in Settings")
        case .used: String(localized: "an agent used it here")
        case .localPage: String(localized: "a local page is open here")
        case .noWebApp: String(localized: "no web app found")
        }
    }
}
