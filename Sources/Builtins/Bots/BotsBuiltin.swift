import AppKit
import Core
import KelpKit

extension Builtins {
    /// The user's OpenBot bots: their faces at the sidebar's foot, and their names in ⌘P. Their chats are sessions, so
    /// Agents draws them.
    package static let bots = Builtin(
        "kelp.bots", "Bots", "Your OpenBot bots: who works, who needs you, and a chat with each.",
        icon: "person.2"
    ) { app in
        Contributions(
            sidebarSections: [
                SidebarSection(id: "bots", foot: true, title: "Bots", shown: SettingKeys.botsInSidebar) {
                    BotFaces(app: app)
                }
            ],
            // Watched with the faces hidden too: a bot's chat is named and drawn from this wherever it shows.
            launched: [{ app.watch(.bots) }],
            quickSections: [
                QuickSection("Bots") { typed in
                    let typed = typed.lowercased()
                    return Bots.all(app).filter { !typed.isEmpty && $0.name.lowercased().contains(typed) }.map { bot in
                        QuickItem(
                            bot.name, detail: bot.title ?? "OpenBot", image: app.catalog.icon(bot.agent),
                            open: { Bots.open(bot, app) })
                    }
                }
            ])
    }
}
