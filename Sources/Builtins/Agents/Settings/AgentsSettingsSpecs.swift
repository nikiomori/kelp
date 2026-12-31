import Agents
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

extension Builtins {
    /// Settings › Agents, Notifications, Phone, Agent Catalog and Terminal.
    static func agentsSettings(_ app: AppModel) -> [SettingsSection] {
        [agentsSection(app), notificationsSection(app), phoneSection(app), catalogSection(app), terminalSection]
    }

    /// Settings › Agents.
    private static func agentsSection(_ app: AppModel) -> SettingsSection {
        SettingsSection(
            id: "agents", title: "Agents", icon: "sparkles",
            specs: overviewSpecs(app) + [
                s(
                    SettingKeys.defaultAgent, "Default agent", .enum,
                    "Used by New Agent. More agents are in the Agent Catalog.",
                    options: app.catalog.all.map(\.id),
                    // The choices are the agents installed now, shown by name. They are worked out when the row shows,
                    // not when this spec is declared.
                    choices: SettingChoices(
                        options: { app.catalog.installed.map(\.id) },
                        name: { app.catalog.name($0) })),
                s(
                    SettingKeys.commandsBar, "Show the commands an agent runs", .boolean,
                    "A line under its terminal with the commands it ran.",
                    help:
                        "A line under Claude Code’s terminal with the shell commands it ran; a click lists them, and a click on one shows what it printed."
                ),
                s(
                    SettingKeys.editInKelp, "Edit agent prompts in Kelp", .boolean,
                    "⌃G opens an agent’s prompt in a tab here.",
                    help: "⌃G in an agent opens its prompt in a tab here. For agents started from now on."),
                s(
                    SettingKeys.chatFontSize, "Font size", .number,
                    "The size of the text in a chat, in points, from 10 to 28.", range: [10, 28],
                    keywords: ["zoom", "text size", "chat font size"]),
                s(
                    SettingKeys.hibernateMinutes, "Pause idle agents", .number,
                    "Paused agents free memory and resume the same conversation.",
                    options: ["0", "15", "30", "60", "240"],
                    labels: labels(["0", "15", "30", "60", "240"], pauseAfter)),
                s(
                    SettingKeys.resumeAfterCrash, "Continue working agents after a crash", .boolean,
                    "One by one, with a pause. Agents you paused yourself wait for you.",
                    help:
                        "When Kelp closes unexpectedly or the Mac restarts while agents are in the middle of a turn, they go on by themselves once Kelp is back, instead of waiting for Continue All. Uses their plans while you’re away."
                ),
                s(
                    SettingKeys.continueAfterLimit, "Continue after a plan limit", .boolean,
                    "Every chat, a minute after its limit resets, even with Kelp’s window closed."),
                s(
                    SettingKeys.updateIdle, "Update idle agents", .boolean,
                    "Restarts into an update after its turn, in the same conversation.",
                    help:
                        "When Claude Code installs an update, an agent restarts into it once its turn is over, in the same conversation. Not while it asks you something, runs anything in the background, or has text in its prompt."
                ),
                s(
                    SettingKeys.updateNotices, "Tell me about agent updates", .boolean,
                    "Once for each new version. Agents that update themselves aren’t shown."),
                s(
                    SettingKeys.recap, "Recap when you’re away", .boolean,
                    "What it did and what’s left, if it finishes while you’re away.",
                    help:
                        "A Claude Code agent that finishes while nobody’s at the Mac says what it did and what’s left, from a fork of its conversation that leaves the conversation as it was. Uses a little of its plan."
                ),
                s(
                    SettingKeys.childReports, "Report back to the parent agent", .boolean,
                    "The other agent’s result or question comes back as input.",
                    help:
                        "When an agent starts another with kelp, the other’s result or question comes to it as input."
                ),
                s(
                    SettingKeys.botsInSidebar, "Show OpenBot bots", .boolean,
                    "Their faces at the bottom of the sidebar, once OpenBot lets Kelp in."),
                s(
                    SettingKeys.keepAwake, "Keep Mac awake", .enum,
                    "While Agents Work lets the screen sleep; Always keeps it on.",
                    options: ["agents", "always", "off"],
                    labels: [
                        "agents": String(localized: "While Agents Work"), "always": String(localized: "Always"),
                        "off": String(localized: "Never")
                    ], look: .segments, keywords: ["sleep", "caffeinate"]),
                s(
                    SettingKeys.readPlans, "Show plan limits", .boolean,
                    "At the bottom of the sidebar, read without spending tokens.",
                    help:
                        "How much of each agent’s plan is used, at the bottom of the sidebar; read in the background, no tokens.",
                    group: "Plan limits"),
                s(
                    SettingKeys.usageLimits, "Limits to show", .enum,
                    "At the bottom of the sidebar: the fullest limit, or a row for each agent.",
                    options: ["fullest", "all"],
                    labels: [
                        "fullest": String(localized: "Fullest Limit"), "all": String(localized: "All Agents")
                    ],
                    look: .segments, group: "Plan limits", requires: SettingKeys.readPlans.key),
                s(
                    SettingKeys.usageResets, "Reset time beside a limit", .boolean,
                    "Only when it resets within 12 hours.",
                    group: "Plan limits", requires: SettingKeys.readPlans.key),
                s(
                    SettingKeys.usagePace, "Even pace mark", .boolean,
                    "A tick where an even pace would be by now.",
                    help: "A tick on the bar: how much would be used by now, spending evenly until the reset.",
                    group: "Plan limits", requires: SettingKeys.readPlans.key),
                s(
                    SettingKeys.alertAt, "Warn about limits at", .enum,
                    "A notification at this level, and again at 95%.",
                    options: ["off", "70", "80", "90"],
                    labels: labels(["off", "70", "80", "90"]) {
                        $0 == "off" ? String(localized: "Off") : "\($0)%"
                    },
                    group: "Plan limits", requires: SettingKeys.readPlans.key)
            ] + skillSpecs, custom: { AnyView(AccountsSettings(app: app)) },
            keywords: ["Accounts"], order: 30,
            previews: ["Plan limits": { AnyView(LimitsSample()) }],
            ends: [overviewGroup: { AnyView(OverviewNotesRow(app: app)) }])
    }

    /// The skill settings sit under one heading with one line of help each, because three "Skill:" titles with
    /// three-line help read as a wall of text.
    private static var skillSpecs: [SettingSpec] {
        [
            s(
                SettingKeys.skillExtensions, "Write Kelp extensions", .boolean,
                "Ask Claude Code for a panel, tab or command: it knows how to make one.",
                group: "Claude Code skills",
                icon: ("puzzlepiece.extension.fill", NSColor(hex: 0xA2845E))),
            s(
                SettingKeys.skillSettings, "Change Kelp settings", .boolean,
                "Claude Code reads and changes these settings when you ask.", group: "Claude Code skills",
                icon: ("gearshape.fill", NSColor(hex: 0x8E8E93))),
            s(
                SettingKeys.skillTerminals, "Run commands in Kelp tabs", .boolean,
                "Tests and servers run in a tab you can watch; Claude Code reads what they print.",
                group: "Claude Code skills",
                // A terminal's near-black, made lighter in dark mode, where it sank into the background.
                icon: (
                    "terminal.fill", .dynamic(light: NSColor(hex: 0x3A3A3C), dark: NSColor(white: 0.42, alpha: 1))
                )),
            s(
                SettingKeys.skillAgents, "Hand work to other agents", .boolean,
                "Claude Code can start another agent with kelp and gets its result back.",
                group: "Claude Code skills",
                icon: ("sparkles", NSColor(hex: 0xAF52DE))),
            s(
                SettingKeys.skillArtifacts, "Make docs and reviews", .enum,
                "Codex, Grok and others put a doc, or choices for you to pick from, on a page beside them.",
                help:
                    "Codex, Grok and others put a doc, or choices for you to pick from, on a page beside them. Claude Code makes them in its own artifacts on claude.ai; All Agents gives it Kelp’s pages too.",
                options: ["auto", "all", "off"],
                labels: [
                    "auto": String(localized: "Agents Without Their Own"), "all": String(localized: "All Agents"),
                    "off": String(localized: "Off")
                ], group: "Claude Code skills",
                icon: ("doc.text.fill", NSColor(hex: 0x30B0C7))),
            s(
                SettingKeys.skillVM, "Run commands in Kelp machines", .boolean,
                "Claude Code runs Linux builds, tests and servers in a machine of yours, not on this Mac.",
                group: "Claude Code skills",
                icon: ("shippingbox.fill", NSColor(hex: 0x34C759))),
            s(
                SettingKeys.skillDatabases, "Query the project’s databases", .boolean,
                "Claude Code reads your databases through Kelp, never their passwords; a change waits for "
                    + "your Allow.",
                group: "Claude Code skills",
                icon: ("cylinder.split.1x2.fill", NSColor(hex: 0x5856D6))),
            s(
                SettingKeys.skillRoutines, "Add routines", .boolean,
                "Ask Claude Code for work on a schedule: it adds a routine once you allow it.",
                group: "Claude Code skills",
                icon: ("clock.arrow.circlepath", NSColor(hex: 0xFF9500))),
            s(
                SettingKeys.skillTasks, "Work on tasks", .boolean,
                "Claude Code ticks the steps of the task it was started for and proposes new ones to your inbox.",
                group: "Claude Code skills",
                icon: ("checklist", NSColor(hex: 0x34C759))),
            s(
                SettingKeys.skillBrowser, "Use pages in Kelp’s browser", .enum,
                "Your app in a tab beside it; a project can have its own.",
                help:
                    "Claude Code opens your app in a tab beside it and works in it while you watch. A project can have its own: right-click it.",
                options: ["auto", "on", "off"],
                labels: [
                    "auto": String(localized: "In Web Projects"), "on": String(localized: "Always"),
                    "off": String(localized: "Never")
                ], group: "Claude Code skills",
                icon: ("safari.fill", NSColor(hex: 0x007AFF)))
        ]
    }

    /// Settings › Notifications.
    private static func notificationsSection(_ app: AppModel) -> SettingsSection {
        SettingsSection(
            id: "notifications", title: "Notifications", icon: "bell",
            specs: [
                s(
                    SettingKeys.onWaiting, "When an agent needs you", .enum,
                    "Comes at once, even while you type.",
                    options: ["off", "banner", "sound"], labels: alerts, look: .segments,
                    icon: ("record.circle.fill", NSColor(hex: 0xFF9500)), keywords: ["bell", "beep", "alert"]),
                s(
                    SettingKeys.remindAfter, "Remind if an agent still waits", .enum,
                    "Once. Not after you opened it or muted its row.",
                    options: ["off", "5", "10", "30"],
                    labels: labels(["off", "5", "10", "30"]) {
                        $0 == "off" ? String(localized: "Off") : String(localized: "After \($0) Minutes")
                    }, requires: SettingKeys.onWaiting.key),
                s(
                    SettingKeys.onFinish, "When an agent finishes", .enum,
                    "Turns shorter than the time below stay quiet.",
                    options: ["off", "banner", "sound"], labels: alerts, look: .segments,
                    icon: ("checkmark", NSColor(hex: 0x8E8E93)), keywords: ["bell", "beep", "alert"]),
                s(
                    SettingKeys.quietUnder, "Stay quiet for turns under", .number,
                    "Finished agents only; the row shows them either way.",
                    options: ["0", "10", "20", "30", "60"],
                    labels: labels(["0", "10", "20", "30", "60"]) {
                        $0 == "0" ? String(localized: "Off") : String(localized: "\($0) Seconds")
                    }, requires: SettingKeys.onFinish.key),
                s(
                    SettingKeys.onError, "When an agent fails", .enum, "Every failure, however short the turn.",
                    options: ["off", "banner", "sound"],
                    labels: alerts, look: .segments, icon: ("xmark", NSColor(hex: 0xFF3B30)),
                    keywords: ["bell", "beep", "alert"]),
                s(
                    SettingKeys.holdBanners, "Hold finished agents while you type", .boolean,
                    "They come as one when you stop; questions come at once.",
                    help:
                        "A finished or failed agent’s banner waits until you stop typing in Kelp for 20 seconds, then they come as one. Questions come at once."
                ),
                s(
                    SettingKeys.dockStrip, "Show agents above the Dock", .enum,
                    "With Kelp behind another app: see them work and answer from there.",
                    options: ["always", "needed", "off"],
                    labels: [
                        "needed": String(localized: "When Needed"), "always": String(localized: "Always"),
                        "off": String(localized: "Never")
                    ], look: .pictures, group: "Dock",
                    choices: SettingChoices(picture: { AnyView(DockStripPicture(option: $0)) })),
                s(
                    SettingKeys.dockStripComesFor, "Comes up for", .enum,
                    "A row you muted stays quiet here too.",
                    options: ["questions", "failures", "all"],
                    labels: [
                        "questions": String(localized: "Questions"),
                        "failures": String(localized: "Questions and Failures"),
                        "all": String(localized: "Anything New")
                    ], group: "Dock", requires: SettingKeys.dockStrip.key + "=needed"),
                s(
                    SettingKeys.dockStripFullScreen, "Over full-screen apps", .boolean,
                    "Off: a film or a talk stays clear of it; a banner still tells you.",
                    group: "Dock", requires: SettingKeys.dockStrip.key),
                s(
                    SettingKeys.dockIcon, "Dock icon", .enum,
                    "What Kelp’s icon in the Dock shows. Also in its menu, on a right-click.",
                    options: ["icon", "agents", "usage"],
                    labels: [
                        "agents": String(localized: "Agents"), "usage": String(localized: "Plan Usage"),
                        "icon": String(localized: "App Icon")
                    ], look: .pictures, group: "Dock",
                    choices: SettingChoices(picture: { AnyView(DockIconPicture(option: $0)) })),
                s(
                    SettingKeys.phoneURL, "Phone notifications", .string,
                    "When you’ve been away 5 minutes or Kelp is closed.",
                    help:
                        "When an agent asks, fails or hits a limit and you’ve been away for 5 minutes or Kelp is closed. Anyone who knows this address can read what’s sent.",
                    group: "Phone", placeholder: "https://ntfy.sh/your-topic"),
                s(
                    SettingKeys.phoneDetails, "Show what the agent says on the phone", .boolean,
                    "Off: the agent’s and the workspace’s names only. For the address above and for paired phones.",
                    group: "Phone")
            ], custom: { AnyView(TestNotificationRow(app: app)) }, order: 50)
    }

    /// Settings › Agent Catalog: every agent Kelp knows, on a page of its own.
    private static func catalogSection(_ app: AppModel) -> SettingsSection {
        SettingsSection(
            id: "catalog", title: "Agent Catalog", icon: "square.grid.2x2", specs: [],
            custom: { AnyView(AgentsSettings(app: app)) }, keywords: app.catalog.all.map(\.name),
            fillsPane: true,
            order: 40)
    }

    /// Settings › Terminal.
    private static var terminalSection: SettingsSection {
        SettingsSection(
            id: "terminal", title: "Terminal", icon: "terminal",
            specs: [
                s(SettingKeys.terminalFontFamily, "Font", .font, "Default: the theme’s / Ghostty’s font."),
                s(SettingKeys.terminalFontSize, "Font size", .number, "In points, from 8 to 40.", range: [8, 40]),
                s(
                    SettingKeys.cursorStyle, "Cursor style", .enum, options: ["block", "bar", "underline"],
                    look: .pictures, choices: SettingChoices(picture: SettingSamples.cursor), keywords: ["caret"]),
                s(SettingKeys.optionAsAlt, "Option key sends Alt", .boolean),
                s(
                    SettingKeys.cleanCopy, "Copy text without borders", .boolean,
                    "Drops box borders and an agent’s gutter, and rejoins lines it wrapped."),
                s(
                    SettingKeys.useGhosttyConfig, "Also read ~/.config/ghostty/config", .boolean,
                    "Keybindings and other Ghostty options; the theme’s colors still apply."),
                s(
                    SettingKeys.tmux, "Run terminals inside tmux", .boolean,
                    "They keep running when Kelp quits or updates.",
                    help:
                        "They keep running when Kelp quits or updates, on the host for a remote project. Closing the tab ends them. Needs tmux."
                )
            ], order: 60,
            previews: ["": SettingSamples.terminal])
    }
}

/// Settings only this built-in reads (the rest are `SettingKeys` in Core).
extension SettingKeys {
    static let commandsBar = Setting("agents.commandsBar", false)
    static let usageResets = Setting("usage.resets", true)
    static let usagePace = Setting("usage.pace", true)
    /// The plan limits whose bar the person showed or hid in the sidebar's foot, as "agent/kind" (`LimitBars`).
    static let usageBarsShown = Setting<[String]>("usage.bars.shown", [])
    static let usageBarsHidden = Setting<[String]>("usage.bars.hidden", [])
    static let dockStripFullScreen = Setting("agents.dockStrip.fullScreen", true)
}

/// Maps each option to the label that `name` gives it.
private func labels(_ options: [String], _ name: (String) -> String) -> [String: String] {
    Dictionary(uniqueKeysWithValues: options.map { ($0, name($0)) })
}

/// The labels for how a notification comes, used by each kind of news.
private let alerts = [
    "sound": String(localized: "Banner + Sound"), "banner": String(localized: "Banner"), "off": String(localized: "Off")
]

/// The label for when an idle agent pauses, like "After 4 Hours".
private func pauseAfter(_ value: String) -> String {
    let minutes = Int(value) ?? -1
    return minutes == 0
        ? String(localized: "Never")
        : minutes == 60
            ? String(localized: "After 1 Hour")
            : minutes > 0 && minutes % 60 == 0
                ? String(localized: "After \(minutes / 60) Hours") : String(localized: "After \(value) Minutes")
}
