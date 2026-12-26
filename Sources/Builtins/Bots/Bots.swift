import AppKit
import Core
import DesignKit
import KelpKit

/// What the faces, ⌘P and Settings do with the user's OpenBot bots.
@MainActor
enum Bots {
    static var openBot: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "app.openbot.desktop") }

    static func all(_ app: AppModel) -> [Bot] { app.latest(BotsEvent.self)?.bots ?? [] }
    static func shown(_ app: AppModel) -> [Bot] { shown(all(app), hidden: app.settings[SettingKeys.hiddenBots]) }
    static func shown(_ bots: [Bot], hidden: [String]) -> [Bot] { bots.filter { !hidden.contains($0.id) } }
    /// The bot's own chat, not a job another agent gave it.
    static func chat(_ bot: Bot, _ app: AppModel) -> Session? {
        app.sessions.first { $0.isBotChat && $0.bot == bot.id }
    }
    /// Whether to say how bots get here: OpenBot is on this Mac and the daemon has said that none lets Kelp in.
    static func offersToConnect(_ app: AppModel) -> Bool {
        app.latest(BotsEvent.self)?.bots.isEmpty == true && openBot != nil
    }

    /// "Juno asks: Allow running npm publish?", "Ada: Working", or the name alone.
    static func tip(_ bot: Bot, _ chat: Session?) -> String {
        guard let chat else { return bot.name }
        switch chat.shownStatus {
        case .waiting where !chat.summary.isEmpty: return String(localized: "\(bot.name) asks: \(chat.summary)")
        case .working: return "\(bot.name): \(chat.stepWords ?? chat.statusWords)"
        default: return chat.cornerStatus == nil ? bot.name : "\(bot.name): \(chat.statusWords)"
        }
    }

    static func open(_ bot: Bot, _ app: AppModel) {
        if let chat = chat(bot, app) { return app.workbench.focus(session: chat.id) }
        Task {
            guard let chat = await app.call(app.workbench.sized(SessionCreate(agent: bot.agent))) else { return }
            app.upsert(chat)
            app.workbench.focus(session: chat.id)
        }
    }

    static func menu(_ bot: Bot, _ app: AppModel) -> NSMenu {
        let menu = NSMenu(), hidden = app.settings[SettingKeys.hiddenBots]
        menu.add(String(localized: "Open")) { open(bot, app) }
        menu.add(String(localized: "Open in OpenBot")) { PreviewLinks.openInOpenBot(bot.id) }
        if let routines = bot.routines, !routines.isEmpty {
            let runs = NSMenu()
            for routine in routines {
                runs.add(routine.name) { Task { await app.call(BotsRunRoutine(bot: bot.id, routine: routine.id)) } }
            }
            menu.add(String(localized: "Run Routine"), submenu: runs)
        }
        menu.addItem(.separator())
        menu.add(String(localized: "Hide \(bot.name)")) {
            app.settings.set(SettingKeys.hiddenBots, hidden + [bot.id])
        }
        if !hidden.isEmpty {
            menu.add(String(localized: "Show Hidden Bots")) { app.settings.set(SettingKeys.hiddenBots, []) }
        }
        return menu
    }

    private static func launch() {
        if let openBot { NSWorkspace.shared.openApplication(at: openBot, configuration: .init()) }
    }

    /// Says where OpenBot's switch is. Kelp doesn't turn it on: it lets every program on this Mac in.
    static func connect(_ app: AppModel) async {
        let alert = NSAlert(
            question: String(localized: "Connect your OpenBot bots"),
            detail: String(
                localized: """
                    In OpenBot, open Server Settings › Agent defaults and turn on Local scripts. Your bots then appear \
                    here by themselves.

                    The switch lets any program on this Mac, your agents too, write to those bots and answer their \
                    questions. You can turn it on for single bots instead.
                    """),
            action: String(localized: "Open OpenBot"), cancel: String(localized: "Hide"))
        if await runSheet(alert) == .alertFirstButtonReturn {
            launch()
        } else {
            app.settings.set(SettingKeys.botsInSidebar, false)
            Banner.show(String(localized: "Bots are hidden. Settings › Agents brings them back."))
        }
    }
}
