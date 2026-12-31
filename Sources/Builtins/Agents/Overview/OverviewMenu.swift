import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// The menu of the manager's logo at the page's foot: where Agents Overview can be talked to, who answers, and what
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

    /// The logo of who answers, which opens the menu.
    struct Button: NSViewRepresentable {
        let app: AppModel
        /// Puts a page the menu names on the stage.
        let show: @MainActor (OverviewPlace.Page) -> Void
        func makeNSView(context: Context) -> IconButton {
            let more = IconButton(nil, tip: String(localized: "More Actions")) {}
            more.onClick = { [weak more, app, show] in
                more?.popUpMenuBelow(OverviewMenu.make(app, show: show))
            }
            return more
        }
        func updateNSView(_ view: IconButton, context: Context) {
            view.image =
                app.catalog.icon(app.settings[SettingKeys.overviewAgent], size: TextSize.of(Metrics.markMenu))
                ?? .symbol("person.crop.circle")
        }
    }
}

/// In the field's place while Agents Overview can't be talked to: what it would do, and the two ways to turn it on. ✕
/// puts it away for good; the menu at the page's foot and Settings keep the choice.
struct OverviewOffer: View {
    let app: AppModel
    /// Turned on here, the field takes this one's place and the keyboard.
    let onEverywhere: () -> Void

    static func shows(_ app: AppModel) -> Bool {
        app.settings[SettingKeys.overviewTalk] == "off" && app.settings[SettingKeys.overviewOffer]
    }

    var body: some View {
        // In a narrow page the buttons stand under the words.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Metrics.gapWide) {
                words.fixedSize()
                Spacer(minLength: 0)
                buttons
                close
            }
            HStack(alignment: .top, spacing: Metrics.gapWide) {
                VStack(alignment: .leading, spacing: Metrics.gapWide) {
                    words.fixedSize(horizontal: false, vertical: true)
                    buttons
                }
                Spacer(minLength: 0)
                close
            }
        }
        .padding(.leading, Metrics.inset).padding(.trailing, Metrics.gap).padding(.vertical, Metrics.gapWide)
        .fieldBox()
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: Metrics.lineGap) {
            Text("Talk to Agents Overview").font(.ui(TextSize.body, weight: .semibold))
            let agent = app.catalog.name(app.settings[SettingKeys.overviewAgent])
            Text("Ask what’s stuck or start agents in any project. Uses your \(agent) plan.")
                .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
        }
    }

    private var buttons: some View {
        HStack(spacing: Metrics.gapWide) {
            Button("On Phone") { app.settings.set(SettingKeys.overviewTalk, "phone") }
            Button("Everywhere") {
                app.settings.set(SettingKeys.overviewTalk, "everywhere")
                onEverywhere()
            }
            .buttonStyle(.borderedProminent)
        }
        .fixedSize()
    }

    private var close: some View {
        Button {
            app.settings.set(SettingKeys.overviewOffer, false)
        } label: {
            Image(systemName: "xmark")
        }
        .buttonStyle(IconButtonStyle(String(localized: "Don’t Offer Again")))
    }
}
