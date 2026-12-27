import AppKit
import Core
import DesignKit
import KelpKit

/// What the faces, ⌘P and Settings do with the user's OpenBot bots.
@MainActor
enum Bots {
    static let appId = "app.openbot.desktop"
    static var openBot: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: appId) }
    static var running: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: appId).first
    }

    static func all(_ app: AppModel) -> [Bot] { app.latest(BotsEvent.self)?.bots ?? [] }
    static func shown(_ app: AppModel) -> [Bot] { shown(all(app), hidden: app.settings[SettingKeys.hiddenBots]) }
    static func shown(_ bots: [Bot], hidden: [String]) -> [Bot] { bots.filter { !hidden.contains($0.id) } }
    /// The bot's own chat, not a job another agent gave it.
    static func chat(_ bot: Bot, _ app: AppModel) -> Session? {
        app.sessions.first { $0.isBotChat && $0.bot == bot.id }
    }
    /// Whether to say how bots get here: OpenBot is on this Mac and has bots, and none lets Kelp in.
    static func offersToConnect(_ app: AppModel) -> Bool {
        app.latest(BotsEvent.self)?.bots.isEmpty == true && hasMore(app) && openBot != nil
    }

    /// Whether OpenBot has bots that don't let Kelp in.
    static func hasMore(_ app: AppModel) -> Bool { app.latest(BotsEvent.self)?.others?.isEmpty == false }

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
        if hasMore(app) { menu.add(String(localized: "Connect More Bots…")) { connect(app) } }
        menu.add(String(localized: "Hide \(bot.name)")) {
            app.settings.set(SettingKeys.hiddenBots, hidden + [bot.id])
        }
        if !hidden.isEmpty {
            menu.add(String(localized: "Show Hidden Bots")) { app.settings.set(SettingKeys.hiddenBots, []) }
        }
        return menu
    }

    static func launch() {
        if let openBot { NSWorkspace.shared.openApplication(at: openBot, configuration: .init()) }
    }

    /// Opens the window that helps with OpenBot's switch.
    static func connect(_ app: AppModel) { app.part { ConnectBots(app: app) }.show() }
}
