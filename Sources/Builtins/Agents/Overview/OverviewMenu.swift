import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// The menu of who answers, in the field: where Agents Overview can be talked to, who answers, and what
/// they should know, and what looks after the tasks beside them.
@MainActor
enum OverviewMenu {
    /// The choices of `SettingKeys.overviewTalk`, in order, with their names.
    static var talks: [(value: String, name: String)] {
        [
            ("off", String(localized: "Off")), ("phone", String(localized: "On Phone")),
            ("everywhere", String(localized: "Everywhere"))
        ]
    }

    /// Who answers and the notes are asked about only while it can be talked to, as in Settings.
    static func make(_ app: AppModel, show: @escaping @MainActor (OverviewPlace.Page) -> Void = { _ in }) -> NSMenu {
        let menu = NSMenu(), talk = app.settings[SettingKeys.overviewTalk]
        menu.addItem(.sectionHeader(title: String(localized: "Talk to Agents Overview")))
        for (value, name) in talks {
            menu.add(name) { app.settings.set(SettingKeys.overviewTalk, value) }.state = value == talk ? .on : .off
        }
        menu.addItem(.separator())
        if talk != "off" {
            addAnswers(menu, app)
            if !app.repos.isEmpty {
                let projects = NSMenu()
                for repo in app.repos {
                    projects.add(repo.name) { show(.project(repo.id)) }.show(
                        ProjectIcon.image(for: repo.path, app: app))
                }
                menu.add(String(localized: "What It Knows About"), submenu: projects)
            }
        }
        menu.add(String(localized: "Helpers")) { show(.helpers) }
        menu.add(String(localized: "Settings…")) {
            app.extensions.run(
                "workbench.openSettings",
                ["section": .string("agents"), "group": .string(Builtins.overviewGroup)])
        }
        return menu
    }

    private static func addAnswers(_ menu: NSMenu, _ app: AppModel) {
        menu.addItem(.sectionHeader(title: String(localized: "Answered by")))
        let plans = Dictionary(UsageView.rows(app).map { ($0.id, $0.lines) }, uniquingKeysWith: { a, _ in a })
        for agent in app.catalog.installed where Session.isAgent(agent.id) {
            let item = menu.add(agent.name) { app.settings.set(SettingKeys.overviewAgent, agent.id) }
            item.show(app.catalog.icon(agent.id))
            item.state = agent.id == app.settings[SettingKeys.overviewAgent] ? .on : .off
            item.badge = used(plans[agent.id] ?? []).map(NSMenuItemBadge.init(string:))
        }
        menu.addItem(.separator())
        menu.add(String(localized: "What It Should Know…")) { openNotes(app) }
    }

    /// "23 % of the week", or of the month for a plan counted by it.
    static func used(_ plan: [UsageView.Line]) -> String? {
        if let week = plan.first(where: { $0.kind == "week" }) {
            return String(localized: "\(OverviewSpent.percent(week.used)) of the week")
        }
        return plan.first { $0.kind == "month" }.map {
            String(localized: "\(OverviewSpent.percent($0.used)) of the month")
        }
    }

    /// Opens the file the user writes for Overview's agent, made when it isn't there.
    static func openNotes(_ app: AppModel) {
        Task {
            guard let path = await app.call(OverviewNotes()) else { return }
            app.workbench.open(files: [URL(fileURLWithPath: path)])
            app.workbench.bringToFront()
        }
    }

    /// The name of who answers, in the field of the manager's conversation. It opens the menu.
    struct Button: View {
        let app: AppModel
        /// Shows a page the menu names.
        let show: @MainActor (OverviewPlace.Page) -> Void
        var body: some View {
            MenuButton { [app, show] menu in
                let made = OverviewMenu.make(app, show: show)
                for item in made.items {
                    made.removeItem(item)
                    menu.addItem(item)
                }
            } label: {
                Text(verbatim: app.catalog.name(app.settings[SettingKeys.overviewAgent])).font(.ui(TextSize.reading))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(PointerButtonStyle()).help(String(localized: "More Actions"))
        }
    }
}
