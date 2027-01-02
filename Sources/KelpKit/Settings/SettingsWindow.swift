import AppKit
import Core
import DesignKit
import SwiftUI

/// The Settings window. Every section comes from an extension's settings schema (plus custom views), and all of it is
/// searchable, like VS Code.
@MainActor
@_spi(Window) public enum SettingsWindow {
    package private(set) static var window: NSWindow?
    /// The workbench language when the window first opened, which is what this launch runs in unless it changed before
    /// that.
    private(set) static var language: String?
    /// Opens Settings at `section`, scrolled to `group`, or to the row of setting `row`, which lights up for a moment
    /// (not under Reduce Motion) so the eye finds it.
    package static func show(_ app: AppModel, section: String? = nil, group: String? = nil, row: String? = nil) {
        if let section { UserDefaults.standard.set(section, forKey: "settings.section") }
        UserDefaults.standard.set(row ?? group ?? "", forKey: "settings.group")
        let fresh = window == nil
        if fresh {
            language = app.settings[SettingKeys.language]
            let created = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 860, height: 600),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            created.title = String(localized: "Settings")
            created.isReleasedWhenClosed = false
            created.animationBehavior = .documentWindow   // the system's own open and close
            created.toolbarStyle = .unified
            // The section's name is the toolbar's own big title (SettingsView), as in Dia's settings.
            created.titleVisibility = .hidden
            // ⌘, brings the window back, so it has no minimize or zoom (HIG › Settings)
            created.standardWindowButton(.zoomButton)?.isEnabled = false
            let host = NSHostingController(rootView: SettingsView().environment(app))
            host.sizingOptions = [.minSize]
            created.contentViewController = host
            created.setContentSize(NSSize(width: 860, height: 600))
            created.setFrameAutosaveName("settings")
            if created.frame.origin == .zero { created.center() }
            window = created
        }
        window?.makeKeyAndOrderFront(nil)
        // AppKit gives a new window's first text field the focus, so Font size opened with its value selected and
        // typing changed it.
        if fresh { DispatchQueue.main.async { window?.makeFirstResponder(nil) } }
    }
}

struct SettingsView: View {
    @AppStorage("settings.section") private var selection = "appearance"
    @State private var query = ""
    /// The sections opened before and after this one while the window is open. ‹ and › (⌘[ ⌘]) walk through them.
    @State private var back: [String] = []
    @State private var forward: [String] = []
    @Environment(AppModel.self) private var app
    private var registry: ExtensionRegistry { app.extensions }

    var body: some View {
        NavigationSplitView {
            // Nothing is selected while search fills the pane; picking a section ends the search.
            List(
                selection: Binding(
                    get: { query.isEmpty ? current : nil }, set: { if let section = $0 { open(section) } })
            ) {
                Section {
                    ForEach(sections) { section in
                        SectionRow(icon: section.icon, title: Text(loc(section.title))).tag(Optional(section.id))
                    }
                }
                Section {
                    // A row of a ForEach, as the sections are, because the list picks a row by the ForEach's id, and a
                    // row standing alone with only a tag couldn't be picked.
                    ForEach(["extensions"], id: \.self) { id in
                        SectionRow(icon: "puzzlepiece.extension", title: Text("Extensions")).tag(Optional(id))
                    }
                }
            }
            // Plain symbols in the text's colour, as in Dia's settings, because the list is read by its words, not by
            // tiles.
            .listItemTint(.monochrome)
            .toolbar(removing: .sidebarToggle)   // a settings window keeps its sections in view (HIG › Settings)
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            Group {
                if !query.isEmpty {
                    SearchResults(query: query, open: open)
                } else if current == "extensions" {
                    ExtensionsSettings()
                } else if let section = registry.all.settings.first(where: { $0.id == current }) {
                    if section.fillsPane { section.custom?() } else { SectionForm(section: section) }
                } else {
                    EmptyState(String(localized: "Pick a Section"), symbol: "gearshape")
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                let mistakes = app.settings.mistakes
                if !mistakes.isEmpty {
                    Mistakes(lines: mistakes) {
                        app.workbench.showFile(SettingsStore.file, line: app.settings.problem.line)
                    }
                }
            }
            .navigationTitle(title)
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button {
                        walk(&back, &forward)
                    } label: {
                        Label("Back", systemImage: "chevron.left")
                    }
                    .keyboardShortcut("[", modifiers: .command).disabled(back.isEmpty).help("Back")
                    Button {
                        walk(&forward, &back)
                    } label: {
                        Label("Forward", systemImage: "chevron.right")
                    }
                    .keyboardShortcut("]", modifiers: .command).disabled(forward.isEmpty).help("Forward")
                }
                SettingsTitle(text: title)
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        app.workbench.showFile(SettingsStore.file)
                    } label: {
                        Label("Open settings.json", systemImage: "curlybraces")
                    }
                    .help("Edit settings.json in the editor")
                }
            }
        }
        .searchable(text: $query, placement: .sidebar, prompt: "Search settings")
        // The window's text follows Text size and the look's typeface, as the rest of the chrome does; a caption or a
        // title that sets its own `.ui` keeps it, and the pictures draw their own.
        .font(font)
        .frame(minWidth: Self.smallest.width, minHeight: Self.smallest.height)
    }
    /// The least the window shrinks to: the section list and a row's title and control side by side.
    private static let smallest = CGSize(width: 720, height: 480)

    /// The body font, read with the chrome's font so the window makes it again when Text size or the look's face
    /// changes.
    private var font: Font {
        _ = app.themes.chromeText
        return .ui(TextSize.body)
    }

    private var sections: [SettingsSection] { registry.all.settings.sorted { $0.order < $1.order } }
    /// The section remembered, or the first one when it's gone (its extension turned off, an old name), so the pane is
    /// never blank.
    private var current: String {
        selection == "extensions" || sections.contains { $0.id == selection }
            ? selection : sections.first?.id ?? selection
    }

    private var title: String {
        if !query.isEmpty { return String(localized: "Search") }
        return loc(
            registry.all.settings.first { $0.id == current }?.title
                ?? (current == "extensions" ? "Extensions" : "Settings"))
    }

    private func open(_ section: String) {
        if section != current || !query.isEmpty {
            back.append(current)
            forward = []
        }
        selection = section
        query = ""
    }

    /// Walks one step back (or forward), putting this section on the other list.
    private func walk(_ from: inout [String], _ to: inout [String]) {
        guard let section = from.popLast() else { return }
        to.append(current)
        selection = section
        query = ""
    }
}

/// What's wrong in settings.json (`SettingsStore.mistakes`), at the top of every page while it lasts: a state at the
/// edge, as `FailureLine` is, with Open to mend it.
private struct Mistakes: View {
    let lines: [String]
    let open: () -> Void
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.gap) {
            Image(systemName: "exclamationmark.triangle").font(.symbol(Metrics.iconSmall)).foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                ForEach(lines, id: \.self) { Text($0) }
            }
            .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            Spacer(minLength: Metrics.gap)
            Button(String(localized: "Open"), action: open).buttonStyle(BarButtonStyle())
        }
        .padding(Metrics.inset)
    }
}

/// A section in the list, with its symbol drawn the way the rest of Kelp's symbols are (`SymbolIcon`: one size and
/// weight, one column, Kelp's own branch symbol). It isn't a Label, because the sidebar list sizes a Label's icon its
/// own way, thin and uneven.
private struct SectionRow: View {
    let icon: String
    let title: Text
    var body: some View {
        HStack(spacing: Metrics.gap) {
            SymbolIcon(icon, size: Metrics.iconLarge).foregroundStyle(.secondary)
            title
        }
    }
}

/// The section's name in the toolbar, shown big as Dia's settings show it, on the toolbar's background (with no glass
/// of its own).
private struct SettingsTitle: ToolbarContent {
    let text: String
    var body: some ToolbarContent {
        if #available(macOS 26, *) {
            ToolbarItem(placement: .navigation) { label }.sharedBackgroundVisibility(.hidden)
            ToolbarSpacer(.flexible)   // settings.json's button at the far end, where it was beside the system's title
        } else {
            ToolbarItem(placement: .navigation) { label }
        }
    }
    private var label: some View {
        Text(text).font(.ui(TextSize.title, weight: .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
    }
}

/// A row's symbol on a coloured tile (`SettingSpec.icon`), as Dia and System Settings show it where a card's rows are
/// about different things. It is a white glyph (filled where the symbol has a `.fill` variant, named so) on a top-lit
/// gradient. The tiles use Apple's light-mode system colours in both modes, as System Settings does, because the
/// dark-mode colours look neon on a tile.
struct SettingsIcon: View {
    let symbol: String, tint: NSColor
    var body: some View {
        Image(systemName: symbol).font(.symbol(Metrics.iconSmall)).foregroundStyle(.white)
            .frame(width: Metrics.iconMenu, height: Metrics.iconMenu)
            .background(
                Color(nsColor: tint).gradient,
                in: RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous)
            )
            .accessibilityHidden(true)   // a picture beside the title, which VoiceOver reads
    }
}

private struct SectionForm: View {
    let section: SettingsSection
    /// A group or a setting's row a link sent us to (`SettingsWindow.show`). The form scrolls to it, then forgets it.
    @AppStorage("settings.group") private var target = ""
    /// The row a link opened, lit for a moment (`light`), and what puts it out.
    @State private var lit: String?
    @State private var fade = Debounce()
    /// The Editor's rows for one language's files ("" for all files), stored in settings.json as `"[markdown]": { … }`.
    @State private var language = ""
    @Environment(AppModel.self) private var app
    private var store: SettingsStore { app.settings }

    var body: some View {
        let groups = section.groups
        ScrollViewReader { scroller in
            Form {
                if section.perLanguage { LanguagePicker(language: $language) }
                ForEach(groups.indices, id: \.self) { index in
                    let rows = groups[index].1.filter {
                        (language.isEmpty || $0.perLanguage == true) && store.meets($0.requires)
                    }
                    // Its titles keep one column whichever of its rows show.
                    let tiled = SettingRow.tiled(groups[index].1)
                    // A group whose own view does the setting (a list that picks a model) shows with no rows.
                    let shown = groups[index].0.flatMap { language.isEmpty ? section.previews[$0] : nil }
                    if rows.isEmpty && shown == nil {
                        EmptyView()
                    } else if let title = groups[index].0 {
                        TitledSection(verbatim: loc(title)) {
                            section.previews[title]?()
                            ForEach(rows) { row($0, tiled: tiled) }
                            section.ends[title]?()
                        }.id(title)
                    } else {
                        Section {
                            section.previews[""]?()
                            ForEach(rows) { row($0, tiled: tiled) }
                        }
                    }
                }
                section.custom?()
            }
            .formStyle(.grouped)
            .onAppear { go(scroller) }
            .onChange(of: target) { _, _ in go(scroller) }
        }
    }

    private func row(_ spec: SettingSpec, tiled: Bool) -> some View {
        SettingRow(spec: spec, language: language.isEmpty ? nil : language, tiled: tiled, lit: lit == spec.key)
            .id(spec.key)
    }

    private func go(_ scroller: ScrollViewProxy) {
        guard !target.isEmpty else { return }
        let group = target
        target = ""
        DispatchQueue.main.async {   // after the form has its rows
            scroller.scrollTo(group, anchor: .top)
            light(group)   // a setting's row, when the link named one
        }
    }

    /// Lights row `key` and lets it go out, more slowly than it came; under Reduce Motion it doesn't light.
    private func light(_ key: String) {
        guard let key = SettingsLink.lit(key) else { return }
        withAnimation(.easeOut(duration: Motion.appear)) { lit = key }
        fade.after(Motion.flash) {
            withAnimation(.easeIn(duration: Motion.disappear)) { if lit == key { lit = nil } }
        }
    }
}

/// A link into Settings (⌘P, a banner) lights the row it opened, briefly.
@MainActor enum SettingsLink {
    /// The row to light for a link to `key`: none under Reduce Motion, where nothing moves by itself.
    static func lit(_ key: String) -> String? { Motion.reduced || key.isEmpty ? nil : key }
}

private struct SearchResults: View {
    let query: String
    let open: (String) -> Void
    @Environment(AppModel.self) private var app
    var body: some View {
        let found = SettingsSearch.find(query, in: app.extensions.all.settings + [Self.extensions])
        let keys = KeyBindings.entries().contains { KeyBindings.matches($0, query) }
        Form {
            if found.isEmpty, !keys {
                EmptyState(String(localized: "No Settings Match “\(query)”"), symbol: "magnifyingglass", lifted: false)
            }
            ForEach(found) { result in
                TitledSection(verbatim: result.title) {
                    ForEach(result.specs) { spec in
                        SettingRow(spec: spec, tiled: SettingRow.tiled(result.specs)) { open(result.section.id) }
                    }
                    ForEach(result.screens, id: \.self) { word in
                        // The word goes along, so the Agent Catalog opens on the agent it names (it has no search of
                        // its own).
                        LabeledContent(word) {
                            Button("Open") {
                                UserDefaults.standard.set(word, forKey: "settings.group")
                                open(result.section.id)
                            }
                        }
                    }
                }
            }
            if keys { KeyboardSettings(query: query) }
        }
        .formStyle(.grouped)
    }

    /// The Extensions page, which is the window's own and not a section an extension gave.
    private static let extensions = SettingsSection(
        id: "extensions", title: "Extensions", icon: "puzzlepiece.extension", specs: [],
        keywords: ["Extensions", "Library"])
}
