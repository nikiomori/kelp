import Core
import DesignKit
import KelpKit
import SwiftUI

/// What looks after the tasks beside the manager, by rules and with no agent, and how many agents work on each machine.
/// It opens from the menu in the manager's field.
struct OverviewHelpers: View {
    let stage: Stage
    /// Stops watching when this page goes.
    @State private var watched: Watched?
    private var app: AppModel { stage.app }

    var body: some View {
        StageFrame {
            StageHead(
                app: app, agent: stage.managerAgent, words: String(localized: "Manager"),
                chat: { [place = stage.place] in place.show(.manager) },
                back: stage.back)
        } content: {
            section(String(localized: "Helpers")) {
                helper(
                    "arrow.triangle.merge", String(localized: "Merges"),
                    String(localized: "Kelp lines them up by itself. A task’s agent wakes only for a conflict"),
                    SettingKeys.overviewMerges)
                Divider()
                helper(
                    "gearshape", String(localized: "Load"),
                    String(localized: "Kelp decides how many agents run at once"), SettingKeys.overviewLoad)
            }
            let places = app.latest(AgentPlacesEvent.self)?.places ?? []
            if !places.isEmpty {
                section(String(localized: "Where agents run")) {
                    ForEach(places, id: \.host) { place in
                        if place != places.first { Divider() }
                        PlaceRow(place: place)
                    }
                }
            }
        } foot: {
        }
        .task {
            guard watched == nil else { return }
            let watching = Watched(.agentPlaces, in: app)
            (watching.key, watched) = ("", watching)
        }
    }

    /// A helper with its switch.
    private func helper(_ symbol: String, _ name: String, _ words: String, _ setting: Setting<Bool>) -> some View {
        let on = Binding(
            get: { [app] in app.settings[setting] }, set: { [app] in app.settings.set(setting, $0) })
        return HStack(spacing: Metrics.inset) {
            Image(systemName: symbol).font(.ui(TextSize.body)).foregroundStyle(.secondary)
                .frame(width: Metrics.iconSlot).accessibilityHidden(true)
            HelperWords(name: name, words: words)
            Toggle(name, isOn: on).toggleStyle(.switch).controlSize(.small).labelsHidden()
        }
        .padding(.vertical, Metrics.gapWide)
    }

    private func section(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: title).font(.ui(TextSize.row, weight: .medium)).foregroundStyle(.secondary)
                .padding(.bottom, Metrics.gapTight).accessibilityAddTraits(.isHeader)
            Divider()
            rows()
        }
    }
}

/// A helper's or a machine's name with a line about it, which takes what the row leaves.
private struct HelperWords: View {
    let name: String, words: String
    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.lineGap) {
            Text(verbatim: name).font(.ui(TextSize.body, weight: .semibold))
            Text(verbatim: words).font(.ui(TextSize.row)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A machine: how many agents work there, and a dot for each place, blue where one works.
struct PlaceRow: View {
    let place: AgentPlaces

    var body: some View {
        HStack(spacing: Metrics.inset) {
            HelperWords(name: place.host ?? String(localized: "This Mac"), words: Self.words(place))
            HStack(spacing: Metrics.gapTight) {
                ForEach(0..<max(place.most ?? 0, place.working), id: \.self) { index in
                    Circle().fill(Color(nsColor: index < place.working ? .textBlue : .tertiaryLabelColor))
                        .frame(width: Metrics.legendDot, height: Metrics.legendDot)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.vertical, Metrics.gapWide).accessibilityElement(children: .combine)
    }

    /// "2 of 3 at work. The next one waits, the Mac is busy", or "1 of 3 at work, over SSH".
    static func words(_ place: AgentPlaces) -> String {
        let count =
            place.most.map { String(localized: "\(place.working) of \($0) at work") }
            ?? String(localized: "\(place.working) at work")
        if place.host != nil { return String(localized: "\(count), over SSH") }
        guard place.waiting > 0, place.free == 0 else { return count }
        return place.isBusy
            ? String(localized: "\(count). The next one waits, the Mac is busy")
            : String(localized: "\(count). The next one waits for a place")
    }
}

extension AgentPlacesEvent: Pushed {
    package var key: String { "" }
    package static var forgottenWith: WatchTopic? { .agentPlaces }
}
