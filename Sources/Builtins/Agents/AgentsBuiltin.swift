import Agents
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import TerminalKit
import WorkbenchKit

extension Builtins {

    /// Whether the key that ran a command is held down (`event` is one of its repeats): holding ⌘T or ⌘D makes one
    /// terminal, not one per repeat. Only a key's event is asked, as asking a click raises.
    static func held(_ event: NSEvent? = currentEvent()) -> Bool {
        event?.type == .keyDown && event?.isARepeat == true
    }
    /// The event the command at hand came with: tests give their own.
    static var currentEvent: @MainActor () -> NSEvent? = { NSApp.currentEvent }

    package static let agents = Builtin(
        "kelp.agents", "Agents & Terminals", "Agent sessions and terminals as tabs.",
        icon: "sparkles", essential: true
    ) { app in
        let addons: LiveAddons = app.part { LiveAddons() }   // the one the panel on screen was built with
        ChatText.follow(app)
        // A chat that asks is answered where the user is. The card is made the first time it's needed.
        app.workbench.answerHere = { session, place in app.part { AnswerHere(app) }.open(session, at: place) }
        app.asks = { AskTold.of(app).line($0) }
        app.workbench.takeDrop = { chat, dropped, told in
            // A paused agent's pane, made for this, would wake it.
            let pane = SessionTab.of(chat, in: app, makes: app.session(chat)?.status != .paused)?.pane
            // A terminal with no agent on its line (paused, its host gone) would lose it.
            guard let pane, pane.chat != nil || pane.attached else { return false }
            return pane.take(dropped, told: told)
        }
        app.workbench.openDocument = { chat in Task { await ChatDocument.open(chat, in: app) } }
        return Contributions(
            panels: [
                PanelSpec(id: "addons", title: "Skills & MCP", icon: "powerplug", extensionId: "kelp.agents") {
                    let panel = AddonsPanel(app: app)
                    addons.panel = panel
                    return panel
                }
            ],
            editors: [EditorSpec(id: "agents.usage", title: "Usage", icon: "chart.bar", last: true) { _ in "usage:" }],
            commands: [
                CommandSpec(id: "agents.new", title: "New Agent", key: "opt+cmd+t") { args in
                    starter(app)?.newAgent(args["agent"]?.string, prompt: args["prompt"]?.string)
                },
                cmd("terminal.new", "New Terminal", "cmd+t") { if !held() { starter(app)?.newTerminal() } },
                cmd("terminal.tmux", "Attach to tmux Session…") { app.workbench.showTmuxSessions() },
                // ⌘D goes along the pane's long side: to the right in a wide pane, below in a tall one. Right and
                // Below go where they say.
                cmd("terminal.splitBeside", "New Terminal Beside", "cmd+d", keywords: ["split"]) {
                    if !held() { app.workbench.splitTerminal(nil) }
                },
                cmd("terminal.splitRight", "New Terminal to the Right", keywords: ["split right"]) {
                    if !held() { app.workbench.splitTerminal(.right) }
                },
                cmd("terminal.splitDown", "New Terminal Below", "shift+cmd+d", keywords: ["split down"]) {
                    if !held() { app.workbench.splitTerminal(.down) }
                },
                cmd("agents.sideBySide", "Agents Side by Side", "ctrl+cmd+t") { app.workbench.toggleSideBySide() },
                cmd("agents.nextNeedingYou", "Show Agent Needing You", "shift+cmd+u") {
                    app.workbench.showNextNeedingAttention()
                },
                cmd("agents.usage", "Usage", "opt+cmd+u") { app.workbench.open("usage:") },
                cmd("agents.overview", "Agents Overview") { app.workbench.open("overview:") },
                cmd("agents.history", "Session History", "shift+cmd+h") { HistoryWindow.of(app).show() },
                // Works like Caffeine. While ticked, it keeps the Mac awake, and unticking it goes back to the
                // setting's default.
                cmd("power.keepAwake", "Keep Mac Awake") {
                    let always = app.settings[SettingKeys.keepAwake] == "always"
                    app.settings.set(SettingKeys.keepAwake, always ? nil : "always")
                }
            ] + addonsCommands(addons) + promptCommands(app) + [insertFileCommand(app)],
            settings: agentsSettings(app),
            tabs: [
                TabProvider(
                    schemes: ["session"], make: { SessionTab(uri: $0, app: app) },
                    placeholder: { uri in
                        let session = app.session(TabURI.body(uri))
                        let title = session.map(app.catalog.displayName) ?? String(localized: "Session")
                        return (title, app.catalog.icon(session?.agent), title)
                    },
                    badge: { uri in
                        let sid = TabURI.body(uri)
                        return .of(app.session(sid), meter: app.latest(ContextEvent.self, sid)?.shown)
                    },
                    releasable: true,
                    closeUnbuilt: { await SessionTab.close(app, session: TabURI.body($0)) },
                    menu: { SessionTab.menu(app, $0, uri: $1, workspace: $2, openBeside: $3) }),
                TabProvider(
                    schemes: ["usage"],
                    make: {
                        HostedTabContent(
                            uri: $0, title: String(localized: "Usage"), icon: "chart.bar", app: app,
                            UsageReportView(app: app))
                    },
                    placeholder: { _ in (String(localized: "Usage"), .symbol("chart.bar"), nil) }),
                TabProvider(
                    schemes: ["overview"],
                    make: { OverviewTab(uri: $0, app: app) },
                    placeholder: { _ in (String(localized: "Agents Overview"), .symbol("rectangle.3.group"), nil) },
                    ownScreen: true),
                TabProvider(
                    schemes: ["subagent"], make: { SubagentTab(uri: $0, app: app) },
                    placeholder: { _ in (String(localized: "Subagent"), .symbol("list.bullet.rectangle"), nil) })
            ],
            // The plan limits show in the sidebar's foot, and each new reading is handled as it lands (for its pace and
            // its notifications). A note on the limits sits beside each agent wherever agents are chosen.
            sidebarSections: [
                SidebarSection(id: "limits", foot: true, title: "Plan Limits", shown: SettingKeys.readPlans) {
                    UsageFooter.make(app)
                }
            ],
            pushed: [{ LimitWatch.of(app).landed($0) }],
            plans: PlanNote.words(app),
            // Starts the strip over the Dock, which shows while Kelp is behind another app, and puts its items in the
            // Dock icon's menu. Also starts the context rings on agents' tabs, watched for the workspace on screen, and
            // the offers to continue the agents Kelp's going down cut short and to update those with a newer version.
            launched: [
                { AgentStrip.of(app).start() }, { ContextRings.start(app) }, { InterruptedAgents.start(app) },
                { UpdateNotices.start(app) }, { AskTold.of(app).start() }
            ],
            dockMenu: [{ AgentStrip.of(app).dockItems($0) }],
            dockUsage: { LimitWatch.dockFace(app) },
            skills: [terminalsSkill, agentsSkill],
            // A phone that just paired (the Mac names it, with Remove), and one that reads a chat in another language.
            events: [
                {
                    guard let paired = $0 as? PhonePairedEvent else { return false }
                    PhoneSettings.paired(paired, app: app)
                    return true
                },
                {
                    guard let asked = $0 as? PhoneTranslateEvent else { return false }
                    PhoneTranslating.asked(asked, app: app)
                    return true
                }
            ],
            quickSections: [SaidRows.section(app), OutputRows.section(app)],
            statistics: { await ProjectStatistics.view(app, $0) },
            startField: { ChatStart($0, app) }
        )
    }
}

// How the app keeps what the daemon pushes about agents' commands. These are the Agents built-in's own event kinds,
// not the shell's.
extension CommandsEvent: Pushed {
    package var key: String { session }
    package static var forgottenWith: WatchTopic? { .commands }
}

/// ⌘↑ and ⌘↓ go to the previous and next prompt in the terminal in front (the marks of Kelp's shell integration).
/// Elsewhere they are off, so an editor keeps the keys. Reset Terminal is the terminal's right-click item.
@MainActor private func promptCommands(_ app: AppModel) -> [CommandSpec] {
    let pane: @MainActor () -> PaneView? = {
        guard let tab = app.workbench.focusedContent as? SessionTab, app.session(tab.sessionId)?.isTerminal == true
        else { return nil }
        return tab.pane
    }
    let terminal: @MainActor () -> GhosttyTerminalView? = { pane()?.ghostty }
    let quoting: @MainActor () -> PaneView? = {   // the agent in front, with text selected in its reply
        guard let pane = (app.workbench.focusedContent as? SessionTab)?.pane,
            app.session(pane.sessionId)?.isAgent == true, pane.ghostty?.hasSelection == true
        else { return nil }
        return pane
    }
    let chat: @MainActor () -> ChatModel? = {   // the chat in front, when its model can be changed from here
        guard let model = (app.workbench.focusedContent as? SessionTab)?.pane.chat?.model, model.canChoose
        else { return nil }
        return model
    }
    let marked: @MainActor () -> ChatModel? = {   // the chat in front, when it has marks to go between
        guard let model = (app.workbench.focusedContent as? SessionTab)?.pane.chat?.model, !model.marked.isEmpty
        else { return nil }
        return model
    }
    let talking: @MainActor () -> ChatModel? = {
        (app.workbench.focusedContent as? SessionTab)?.pane.chat.map(\.model)
    }
    return [
        .front(
            id: "chat.dictate", title: "Dictate", key: "opt+cmd+v",
            target: { Voice.of(app).canListen ? talking() : nil }
        ) { $0.voice.toggle($0) },
        .front(id: "chat.readAloud", title: "Read Replies Aloud", target: talking) {
            $0.voice.read($0, !$0.voice.reads($0))
        },
        .front(id: "chat.previousMessage", title: "Previous Message", key: "opt+up", target: marked) { $0.goes = -1 },
        .front(id: "chat.nextMessage", title: "Next Message", key: "opt+down", target: marked) { $0.goes = 1 },
        .front(id: "chat.model", title: "Change Model", key: "shift+cmd+m", target: chat) { $0.menu = .model },
        .front(id: "chat.effort", title: "Change Effort", key: "shift+cmd+e", target: chat) { $0.menu = .effort },
        .front(id: "terminal.reset", title: "Reset Terminal", target: pane) { $0.resetTerminal() },
        .front(id: "terminal.quoteInReply", title: "Quote in Reply", target: quoting) { $0.quoteInReply() },
        // ⌘Y, as in the Finder: Quick Look on the path under the pointer, in an agent's pane as in a shell's.
        .front(
            id: "terminal.quickLook", title: "Quick Look", key: "cmd+y",
            target: { (app.workbench.focusedContent as? SessionTab)?.pane }
        ) { $0.quickLookUnderPointer() },
        .front(id: "terminal.previousPrompt", title: "Previous Prompt", key: "cmd+up", target: terminal) {
            $0.perform(action: "jump_to_prompt:-1")
        },
        .front(id: "terminal.nextPrompt", title: "Next Prompt", key: "cmd+down", target: terminal) {
            $0.perform(action: "jump_to_prompt:1")
        }
    ]
}

/// Insert File…: the file picker, whose files go into the agent or terminal in front as a drop of them does (on a host,
/// copied there first). In the palette it says which tab that is.
@MainActor private func insertFileCommand(_ app: AppModel) -> CommandSpec {
    let tab: @MainActor () -> SessionTab? = {
        guard let tab = app.workbench.focusedContent as? SessionTab, app.session(tab.sessionId)?.status != .exited
        else { return nil }
        return tab
    }
    var command = CommandSpec.front(id: "terminal.insertFile", title: "Insert File…", target: tab) { tab in
        Task { await tab.pane.insertFile() }
    }
    command.palette = ({ String(localized: "Its path goes into “\(tab()?.title ?? "")”, as a drop does") }, "plus")
    return command
}

/// The Skills & MCP panel (built when first shown), for the commands that act on it. There is one per app, because
/// `contribute` runs again on every registry reload while the panel built first stays.
@MainActor
private final class LiveAddons { weak var panel: AddonsPanel? }

/// What the Skills & MCP panel's "+", ⋯ and right-click menus do, as commands on the panel on screen and its selected
/// row.
@MainActor private func addonsCommands(_ live: LiveAddons) -> [CommandSpec] {
    let shown: @MainActor () -> AddonsPanel? = { live.panel?.viewIfLoaded?.window == nil ? nil : live.panel }
    let chosen: @MainActor () -> Addon? = { shown()?.chosen }
    return [
        CommandSpec(id: "addons.add", title: "Skills & MCP: Add a Skill or MCP Server…", enabled: { shown() != nil }) {
            _ in shown()?.addAny()
        },
        CommandSpec(id: "addons.newSkill", title: "Skills & MCP: New Skill…", enabled: { shown() != nil }) { _ in
            shown()?.newSkill()
        },
        CommandSpec(
            id: "addons.restartChat", title: "Skills & MCP: Restart This Chat", enabled: { shown()?.shownChat != nil }
        ) { _ in
            shown()?.restart()
        },
        CommandSpec(id: "addons.open", title: "Skills & MCP: Open", enabled: { chosen()?.path != nil }) { _ in
            if let path = chosen()?.path { shown()?.open(path) }
        },
        CommandSpec(
            id: "addons.off", title: "Skills & MCP: Off in This Project",
            enabled: { chosen().map { $0.key != nil && !$0.off } ?? false }
        ) { _ in
            if let key = chosen()?.key { shown()?.flip([key], on: false) }
        },
        CommandSpec(
            id: "addons.on", title: "Skills & MCP: On in This Project",
            enabled: { chosen().map { $0.key != nil && $0.off } ?? false }
        ) { _ in
            if let key = chosen()?.key { shown()?.flip([key], on: true) }
        }
    ]
}

/// Returns what starts agents and terminals in the workspace on screen, and beeps when there is none.
@MainActor private func starter(_ app: AppModel) -> SessionStarter? {
    if app.workbench.starter == nil { NSSound.beep() }
    return app.workbench.starter
}
