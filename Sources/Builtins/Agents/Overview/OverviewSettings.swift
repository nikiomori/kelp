import Core
import DesignKit
import KelpKit
import SwiftUI

extension Builtins {
    static let overviewGroup = "Agents Overview"

    /// Settings › Agents: whether Agents Overview can be talked to, and who answers.
    static func overviewSpecs(_ app: AppModel) -> [SettingSpec] {
        [
            s(
                SettingKeys.overviewTalk, "Talk to Agents Overview", .enum,
                "Starts and steers agents in every project when you ask.",
                options: OverviewMenu.talks.map(\.value),
                labels: Dictionary(uniqueKeysWithValues: OverviewMenu.talks),
                look: .segments, group: overviewGroup),
            s(
                SettingKeys.overviewAgent, "Answered by", .enum, "The agent that reads what you type.",
                options: app.catalog.all.map(\.id), group: overviewGroup,
                requires: "\(SettingKeys.overviewTalk.key)!=off",
                choices: SettingChoices(
                    options: { app.catalog.installed.map(\.id) }, name: { app.catalog.name($0) }))
        ]
    }
}

/// Opens the file the user writes for Overview's agent, made when it isn't there.
struct OverviewNotesRow: View {
    let app: AppModel

    var body: some View {
        if app.settings[SettingKeys.overviewTalk] != "off" {
            LabeledContent {
                Button("Open File") { OverviewMenu.openNotes(app) }
            } label: {
                HStack(spacing: Metrics.gap) {
                    Text("What it should know")
                    HelpMark(
                        text: String(
                            localized: "A file of yours: “reviews go to Codex”, “never touch the server”."))
                }
            }
        }
    }
}
