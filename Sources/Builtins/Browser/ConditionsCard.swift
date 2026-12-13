import Core
import DesignKit
import SwiftUI

extension BrowserTab {
    /// One condition of the page, for a control of the card.
    func condition<Value>(_ path: WritableKeyPath<PageConditions, Value>) -> Binding<Value> {
        Binding {
            self.conditions[keyPath: path]
        } set: { value in
            var next = self.conditions
            next[keyPath: path] = value
            self.test(under: next)
        }
    }
}

/// The lower half of the card under a page's bar: what the page is tested under. A row that can't work says why in its
/// place.
struct ConditionsRows: View {
    let tab: BrowserTab
    let openFlags: () -> Void

    var body: some View {
        let now = tab.conditions
        VStack(spacing: Metrics.gap) {
            row(String(localized: "Size"), changed: now.size != nil) {
                choice("Size", \.size) {
                    Text("Fill the Pane").tag(PageConditions.Size?.none)
                    ForEach(PageConditions.sizes, id: \.size) { Text($0.name).tag(Optional($0.size)) }
                    if let size = now.size, !PageConditions.sizes.contains(where: { $0.size == size }) {
                        Text(PageConditions.name(size)).tag(Optional(size))   // an agent's own
                    }
                }
            }
            row(String(localized: "Processor"), changed: now.slower > 1) {
                if tab.canSlowDown {
                    choice("Processor", \.slower) {
                        Text("Full Speed").tag(1)
                        ForEach(
                            Array(Set([2, 4, 6, 10, PageConditions.slowest, max(2, now.slower)])).sorted(), id: \.self
                        ) {
                            Text(PageConditions.name(slower: $0)).tag($0)
                        }
                    }
                } else {
                    gone
                }
            }
            row(String(localized: "Network"), changed: now.offline) {
                choice("Network", \.offline) {
                    Text("Full Speed").tag(false)
                    Text("Offline").tag(true)
                    Divider()
                    Text("Slow: not in Safari").tag(Bool?.none).selectionDisabled()
                }
                .help("Safari’s engine can slow the network only for all tabs with the same logins at once.")
            }
            row(String(localized: "Graphics acceleration"), changed: !now.graphics) {
                if WebFlags.canDrawWithoutGraphics {
                    toggle("Graphics acceleration", tab.condition(\.graphics))
                } else {
                    gone
                }
            }
            row(String(localized: "Appearance"), changed: now.appearance != nil) {
                choice("Appearance", \.appearance) {
                    Text("Match Kelp").tag(PageConditions.Appearance?.none)
                    Text("Light").tag(Optional(PageConditions.Appearance.light))
                    Text("Dark").tag(Optional(PageConditions.Appearance.dark))
                }
            }
            row(String(localized: "Sound"), changed: false) {
                toggle(
                    "Sound",
                    Binding {
                        !tab.muted
                    } set: {
                        tab.heard.muteChoice = !$0
                    })
            }
            row(String(localized: "Engine flags"), changed: !now.flags.isEmpty) {
                if WebFlags.listed.isEmpty {
                    gone
                } else {
                    Button(action: openFlags) {
                        HStack(spacing: Metrics.gap) {
                            Text(
                                now.flags.isEmpty
                                    ? String(localized: "None Changed") : PageConditions.changed(now.flags.count))
                            Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.tertiary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            Divider()
            HStack {
                Text("Only this tab").font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                Spacer()
                Button("Reset All") {
                    tab.heard.muteChoice = nil
                    tab.test(under: PageConditions())
                }
                .disabled(now == PageConditions() && tab.heard.muteChoice == nil)
            }
        }
        .controlSize(.small)
    }

    private var gone: some View {
        Text("Not on this macOS").font(.ui(TextSize.caption)).foregroundStyle(.secondary)
    }

    /// A row stands out once it is changed.
    private func row(_ name: String, changed: Bool, @ViewBuilder _ control: () -> some View) -> some View {
        HStack {
            Text(name)
            Spacer()
            control()
        }
        .foregroundStyle(changed ? .primary : .secondary)
        .frame(minHeight: Metrics.control)
    }

    private func choice<Value: Hashable>(
        _ name: LocalizedStringKey, _ path: WritableKeyPath<PageConditions, Value>,
        @ViewBuilder _ choices: () -> some View
    ) -> some View {
        Picker(name, selection: tab.condition(path), content: choices).labelsHidden().fixedSize()
    }

    private func toggle(_ name: LocalizedStringKey, _ on: Binding<Bool>) -> some View {
        Toggle(name, isOn: on).toggleStyle(.switch).labelsHidden()
    }
}

/// The engine's flags, in the card's place: the changed ones first, then each group's, with a search.
struct FlagsList: View {
    let tab: BrowserTab
    let back: () -> Void
    @State private var search = ""
    @State private var onlyChanged = 0

    var body: some View {
        let changed = tab.conditions.flags
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            HStack(spacing: Metrics.gap) {
                Button(action: back) { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless).accessibilityLabel(Text("Back"))
                Text("Safari’s Flags").fontWeight(.semibold)
                Spacer()
                Button("Reset") { tab.condition(\.flags).wrappedValue = [:] }.disabled(changed.isEmpty)
            }
            HStack(spacing: Metrics.gapWide) {
                SearchField(String(localized: "corner, canvas, scroll…"), text: $search)
                Segments(
                    labels: [String(localized: "All"), String(localized: "Changed \(changed.count)")],
                    name: String(localized: "Flags"), selection: $onlyChanged)
            }
            let found = WebFlags.listed.filter(matches)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Metrics.gap) {
                    section(String(localized: "Changed"), found.filter { changed[$0.id] != nil })
                    if onlyChanged == 0 {
                        ForEach(Self.groups(found.filter { changed[$0.id] == nil }), id: \.name) {
                            section($0.name, $0.flags)
                        }
                    }
                }
            }
            .frame(height: Metrics.popoverWidth)
            .overlay {
                if found.isEmpty || onlyChanged == 1 && !found.contains(where: { changed[$0.id] != nil }) {
                    Text("No Flags").foregroundStyle(.secondary)
                }
            }
            Text("The page opens again after a change.").font(.ui(TextSize.caption)).foregroundStyle(.secondary)
        }
        .controlSize(.small)
    }

    private func matches(_ flag: WebFlags.Flag) -> Bool {
        search.isEmpty || [flag.name, flag.id, flag.detail].contains { $0.localizedCaseInsensitiveContains(search) }
    }

    static func groups(_ flags: [WebFlags.Flag]) -> [(name: String, flags: [WebFlags.Flag])] {
        flags.reduce(into: []) { groups, flag in
            if groups.last?.name == flag.group {
                groups[groups.count - 1].flags.append(flag)
            } else {
                groups.append((flag.group, [flag]))
            }
        }
    }

    @ViewBuilder private func section(_ name: String, _ flags: [WebFlags.Flag]) -> some View {
        if !flags.isEmpty {
            Text(name).fontWeight(.semibold).padding(.top, Metrics.gap)
            ForEach(flags) { flag in
                let set = tab.conditions.flags[flag.id]
                HStack {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(flag.name).fontWeight(set == nil ? .regular : .semibold)
                        Text(flag.stage).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                    }
                    .help(flag.detail)
                    Spacer()
                    Picker(flag.name, selection: tab.condition(\.flags[flag.id])) {
                        Text(flag.usual ? "Default: On" : "Default: Off").tag(Bool?.none)
                        Text("On").tag(Optional(true))
                        Text("Off").tag(Optional(false))
                    }
                    .labelsHidden().fixedSize()
                }
            }
        }
    }
}
