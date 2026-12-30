import AppKit
import Core
import DesignKit
import SwiftUI
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import BuiltinIssues
@testable import KelpApp
@testable import KelpKit

@MainActor @Test func aPickerListsAValueFromOutsideItsChoices() {
    #expect(SettingRow.shown(["block", "bar"], "bar") == ["block", "bar"])
    #expect(SettingRow.shown(["block", "bar"], "beam") == ["block", "bar", "beam"])
    #expect(SettingRow.shown(["block", "bar"], "") == ["block", "bar"])
}

@Test func aNumberWithARangeStaysInIt() {
    let size = SettingSpec(key: "k", title: "T", type: .number, range: [8, 40])
    #expect(size.clamped(-3) == 8 && size.clamped(13) == 13 && size.clamped(200) == 40)
    #expect(SettingSpec(key: "k", title: "T", type: .number).clamped(-3) == -3)
    #expect(SettingSpec(key: "k", title: "T", type: .number, range: [8]).bounds == nil)   // from an extension.json: ignored
}

@MainActor @Test func searchFindsGroupsSectionsAndWhatAPageDeclares() {
    func row(_ key: String, _ title: String, group: String? = nil) -> SettingSpec {
        SettingSpec(key: key, title: title, type: .boolean, group: group)
    }
    let sections = [
        SettingsSection(
            id: "agents", title: "Agents", icon: "",
            specs: [
                row("a.one", "Keep Mac awake"), row("a.two", "When it fails", group: "Notifications"),
                row("a.three", "When it waits", group: "Notifications")
            ], keywords: ["Accounts"]),
        SettingsSection(id: "links", title: "Integrations", icon: "", specs: [], keywords: ["GitHub", "Linear"])
    ]
    let group = SettingsSearch.find("notifications", in: sections)
    #expect(group.map(\.title) == ["Agents › Notifications"] && group.first?.specs.count == 2)   // one card, the two rows
    #expect(SettingsSearch.find("github", in: sections).map(\.screens) == [["GitHub"]])
    #expect(SettingsSearch.find("account", in: sections).first?.section.id == "agents")
    #expect(SettingsSearch.find("integrations", in: sections).map(\.screens) == [["Integrations"]])
    #expect(SettingsSearch.find("nothing here", in: sections).isEmpty)
}

/// A link into Settings lights the row it opened, except under Reduce Motion, where nothing moves by itself.
@MainActor
@Test(arguments: [(false, "a.key", "a.key"), (true, "a.key", nil), (false, "", nil)] as [(Bool, String, String?)])
func aLinkLightsTheRowItOpened(reduced: Bool, key: String, lit: String?) {
    Motion.pinned = reduced
    defer { Motion.pinned = nil }
    #expect(SettingsLink.lit(key) == lit)
}

/// Every section of Settings with all built-ins on, after `reload` (the theme applies to NSApp).
@MainActor private func allSections() -> (AppModel, [SettingsSection]) {
    _ = testHome
    _ = NSApplication.shared
    let m = AppModel(builtins: Builtins.all)
    m.extensions.reload()
    return (m, m.extensions.all.settings.sorted { $0.order < $1.order })
}

/// Settings' search finds a row by the names of its choices ("sound" finds Banner + Sound) and by its keywords.
@MainActor
@Test(arguments: [
    ("sound", SettingKeys.onWaiting.key), ("beep", SettingKeys.onFinish.key), ("zoom", SettingKeys.textSize.key),
    ("dark mode", SettingKeys.theme.key)
])
func searchFindsAChoiceOrAKeyword(query: String, finds key: String) {
    let sections = allSections().1
    #expect(SettingsSearch.find(query, in: sections).flatMap(\.specs).contains { $0.key == key })
}

/// A row sits in one section: the inspector's icons in Appearance, which its menu is made from too; Git's CI rows in a
/// group of their own. The Dock icon once sat in two sections with two defaults.
@MainActor @Test func eachSettingHasOneShelf() {
    let sections = allSections().1
    let window = sections.first { $0.id == "appearance" }
    #expect(window?.specs.contains { $0.key == "workbench.inspectorIcons" } == true)   // its menu is made from it
    #expect(window?.groups.flatMap(\.1).contains { $0.key == "workbench.inspectorIcons" } == true)   // and in Settings too
    #expect(sections.first { $0.id == "git" }?.groups.map(\.0) == [nil, "CI"])
    let keys = sections.flatMap(\.specs).map(\.key)
    #expect(Set(keys).count == keys.count)
}

/// A drawn choice is an enum row, and every one has its drawings, the shell's or its own (`choices`): a renamed key
/// would leave the shell's drawing nothing.
@MainActor @Test func everyDrawnChoiceHasItsDrawings() {
    let pictured = allSections().1.flatMap(\.specs).filter { $0.look == .pictures }
    #expect(pictured.allSatisfy { $0.type == .enum })
    #expect(Set(pictured.filter { $0.choices?.picture == nil }.map(\.key)) == Set(PictureArt.drawings.keys))
}

/// What an option is called comes from where its setting is declared, the window naming no built-in's key; a row's
/// title has no brackets: what they held is the field's own business, or the help's.
@MainActor @Test func anOptionIsNamedWhereItsSettingIsDeclared() {
    let (m, sections) = allSections()
    #expect(SettingRow.label(SettingKeys.dockStrip.key, "needed", m) == "When Needed")
    #expect(SettingRow.label(SettingKeys.alertAt.key, "80", m) == "80%")
    #expect(SettingRow.label(SettingKeys.hibernateMinutes.key, "240", m) == "After 4 Hours")
    #expect(SettingRow.label(SettingKeys.databaseAccess.key, "ask", m) == "Read, Ask to Change")
    #expect(SettingRow.label(SettingKeys.textSize.key, "large", m) == "Large")   // not named: its value, capitalized
    #expect(sections.flatMap(\.specs).map(\.title).filter { $0.contains("(") } == [])
}

/// Kelp's strings (Resources/Localizable.xcstrings) by English text, and the catalog compiled into a folder of
/// `<locale>.lproj`s, as the app's Resources hold them.
@MainActor private func compiledCatalog() throws -> (strings: [String: [String: String]], compiled: URL) {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    let file = root.appendingPathComponent("Resources/Localizable.xcstrings")
    let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    let entries = try #require(json["strings"] as? [String: [String: Any]])
    let strings = entries.mapValues { entry in
        ((entry["localizations"] as? [String: [String: Any]]) ?? [:]).compactMapValues {
            ($0["stringUnit"] as? [String: Any])?["value"] as? String
        }
    }
    let out = tmp()
    let compile = Process()
    compile.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
    compile.arguments = ["xcstringstool", "compile", file.path, "--output-directory", out.path]
    try compile.run()
    compile.waitUntilExit()
    try #require(compile.terminationStatus == 0)
    return (strings, out)
}
/// Compiled once for every language: it takes two seconds.
@MainActor private let catalog = try? compiledCatalog()

/// An option is named in the user's language, as its row's title is, however its declaration writes the label:
/// Databases' "Agents may" (See Structure, Read…) and Table rows, and code suggestions' On This Mac / In the Cloud, were
/// English in every language. The themes that follow something too, one name on the card and in the setting's choices.
/// The Language row names each language in its own words.
@MainActor @Test(arguments: ["ru", "de", "es", "ja", "zh-Hans"])
func anOptionIsNamedInTheUsersLanguage(locale: String) throws {
    let (m, sections) = allSections()
    let (strings, compiled) = try #require(catalog)
    let bundle = try #require(Bundle(path: compiled.appendingPathComponent("\(locale).lproj").path))
    var checked = 0
    for spec in sections.flatMap(\.specs) where spec.choices?.name == nil && spec.key != SettingKeys.language.key {
        for value in (spec.labels ?? [:]).keys.sorted() {
            let english = SettingRow.label(spec.key, value, m)
            // A count (80%, After 4 Hours) is formatted where it's declared, from a key of its own.
            guard !english.contains(where: \.isNumber) else { continue }
            let translated = strings[english]?[locale]
            #expect(translated != nil, "\(spec.key)=\(value): “\(english)” has no \(locale)")
            #expect(SettingRow.label(spec.key, value, m, in: bundle) == translated ?? english, "\(spec.key)=\(value)")
            checked += 1
        }
    }
    #expect(checked > 40, "\(checked): the labels weren't found")
    for theme in ["auto", "ghostty"] {
        let name = try #require(ThemeGallery.name(following: theme))
        #expect(SettingRow.label(SettingKeys.theme.key, theme, m) == name)
        #expect(strings[name]?[locale] != nil, "the \(theme) theme’s “\(name)” has no \(locale)")
    }
}

/// One of a thing is said in the singular, with its verb: "1 checks failing" and "1 commits made" were on screen. Each
/// phrase as the app fills it in, for one and for three.
@MainActor
@Test(arguments: [
    ("en", "%lld checks failing", "1 check failing", "3 checks failing"),
    ("en", "%lld rows changed", "1 row changed", "3 rows changed"),
    ("en", "%lld changes you made aren’t saved.", "1 change you made isn’t saved.", "3 changes you made aren’t saved."),
    ("en", "%lld pages · %lld projects", "1 page · 1 project", "3 pages · 3 projects"),
    ("de", "%lld commits made", "1 Commit erstellt", "3 Commits erstellt"),
    ("de", "%lld pages · %lld projects", "1 Seite · 1 Projekt", "3 Seiten · 3 Projekte"),
    ("es", "%lld tasks proposed", "1 tarea propuesta", "3 tareas propuestas"),
    ("ru", "%lld open · %lld projects", "Открыто: 1 · проектов: 1", "Открыто: 3 · проектов: 3")
])
func oneIsSaidInTheSingular(locale: String, key: String, one: String, three: String) throws {
    let compiled = try #require(catalog).compiled
    let bundle = try #require(Bundle(path: compiled.appendingPathComponent("\(locale).lproj").path))
    let format = bundle.localizedString(forKey: key, value: nil, table: nil)
    for (count, words) in [(1, one), (3, three)] {
        #expect(String(format: format, locale: Locale(identifier: locale), arguments: [count, count]) == words)
    }
}

/// Settings › Integrations: a service's row says what its status says, and one whose status couldn't be read (no
/// daemon, a read that failed) says so: "Not connected" was wrong, and the read a banner.
@MainActor @Test func anIntegrationsRowSaysWhatItsStatusSays() {
    let rows: [(connected: Bool?, status: String, on: Bool)] = [
        (nil, "Couldn’t check", false),
        (false, "Not connected", false),
        (true, "Connected as ada", true)
    ]
    for row in rows {
        let shown = IntegrationsSettings.connection(row.connected, "Connected as ada")
        #expect(shown == .init(status: row.status, on: row.on), "\(String(describing: row.connected))")
    }
}

/// The welcome's agents: the chosen one first, the best-known after, one row (five) at most.
@MainActor @Test func theWelcomeOffersOneRowOfAgentsTheChosenOneFirst() {
    let installed = ["antigravity", "claude", "codex", "crush", "cursor", "pi"]
    #expect(
        WelcomeSetup.firstAgents(installed, current: "claude") == ["claude", "codex", "cursor", "antigravity", "crush"])
    #expect(WelcomeSetup.firstAgents(installed, current: "pi") == ["pi", "claude", "codex", "cursor", "antigravity"])
    #expect(WelcomeSetup.firstAgents(["crush"], current: "claude") == ["crush"])
}

/// A row's `requires`: on, equal, not equal, read through the defaults.
@MainActor @Test func aRowWaitsForItsParent() {
    _ = testHome
    _ = NSApplication.shared   // the theme applies to NSApp
    let m = AppModel(builtins: Builtins.all)
    m.extensions.reload()
    let s = m.settings
    #expect(s.meets(nil))
    #expect(s.meets("usage.readPlans"))   // true by default
    #expect(!s.meets("phone.url"))   // empty
    #expect(s.meets("agents.dockStrip"))   // "always"
    #expect(!s.meets("agents.dockStrip=needed"))
    #expect(s.meets("agents.dockStrip!=off"))
    let keys = Set(m.extensions.all.settings.flatMap(\.specs).map(\.key))
    let parents = m.extensions.all.settings.flatMap(\.specs).compactMap(\.requires).map {
        String($0.split(whereSeparator: { "=!".contains($0) })[0])
    }
    #expect(Set(parents).subtracting(keys).isEmpty)   // each names a real setting
}

/// The Agent Catalog's ↑ ↓: the next agent as the list shows it, nothing past either end or from one filtered out.
@MainActor @Test func theCatalogsArrowsWalkItsList() {
    let shown = ["claude", "codex", "crush"]
    #expect(AgentsSettings.neighbour(of: "codex", by: 1, in: shown) == "crush")
    #expect(AgentsSettings.neighbour(of: "codex", by: -1, in: shown) == "claude")
    #expect(AgentsSettings.neighbour(of: "crush", by: 1, in: shown) == nil)
    #expect(AgentsSettings.neighbour(of: "gemini", by: 1, in: shown) == nil)
}

/// Every setting declared in code (`SettingKeys`, in Core or the module that reads it) is a row in Settings, which is how
/// search, Quick Open and the agents' settings guide know it, or it's on this list with why. A key left without a row
/// used to go unnoticed: only the people who read the code knew it was there.
@MainActor @Test func everyDeclaredSettingHasARow() throws {
    let noRow = [
        "accounts.profiles": "the accounts are a list of their own, under Settings › Agents",
        "accounts.kelpProfiles": "the profiles are a page of their own, Settings › Profiles",
        "extensions.disabled": "Settings › Extensions' switches",
        "phone.via": "Settings › Phone's switch and its way to this Mac",
        "phone.address": "Settings › Phone's address, under Your Own Address",
        "phone.port": "the port Kelp serves the phone's page on: settings.json only",
        "phone.startAgents": "Settings › Phone's second switch, under the first",
        "phone.relay": "Settings › Phone's switch: the relay's address, another only in settings.json",
        "editor.languageServers": "a language server's own options and settings, by its command: settings.json only",
        "bots.hidden": "Hide in a bot's own menu, and Show Hidden Bots there",
        "keys": "the shortcuts set by hand: Settings › Keyboard is a page of its own",
        "extensions.library": "where the library's index is: settings.json only, for someone running their own",
        "usage.readClaudePlan": "Show plan limits' old name, read while the new one isn't set",
        "usage.bars.shown": "the eyes beside the limits in the plan limits' hover card",
        "usage.bars.hidden": "the eyes beside the limits in the plan limits' hover card",
        "usage.hiddenAgents": "the Agents checks in the plan limits' right-click menu",
        "usage.openRouterCredits": "OpenRouter's 50 or 1,000 a day in the plan limits' right-click menu",
        "overview.offer": "the ✕ of the offer on Agents Overview's page",
        "overview.row": "Hide Agents Overview and Keep in Sidebar in its row's right-click menu",
        "overview.load": "Load's switch on Agents Overview's page of helpers",
        "overview.merges": "Merges' switch on Agents Overview's page of helpers",
        "workbench.inspector.panelOrder": "the inspector's icons as they were dragged",
        "browser.downloads": "Settings › Browser's Downloads go to, with Choose and Reset",
        "browser.translateAlways": "Always Translate in a page's ⋯ menu",
        "browser.agentSites": "Settings › Browser's list of sites, with Remove, and an agent row's Allow",
        "workbench.appLinks": "Settings › General's list of links to other apps, with Remove, and a link's Always",
        "workbench.lightTheme": "Match System's In light mode pop-up, under its card in Settings › Appearance",
        "workbench.darkTheme": "Match System's In dark mode pop-up, under its card in Settings › Appearance",
        "terminal.secureKeyboardEntry": "Edit › Secure Keyboard Entry, a checked item, as in Terminal"
    ]
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    let declaration = /static let \w+ = Setting(?:<[^\n]*?>)?\(\s*"([^"]+)"/
    var declared: Set<String> = []
    let sources = root.appendingPathComponent("Sources")
    for case let file as URL in FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
        .allObjects ?? [] where file.pathExtension == "swift"
    {
        let text = try String(contentsOf: file, encoding: .utf8)
        guard text.contains("= Setting") else { continue }   // the regex is slow, and most files declare none
        for match in text.matches(of: declaration) { declared.insert(String(match.1)) }
    }
    #expect(declared.count > 80, "\(declared.count): the declarations weren't found")
    let app = AppModel(builtins: Builtins.all)
    let rows = Set(Builtins.all.flatMap { $0.contribute(app).settings.flatMap(\.specs).map(\.key) })
    #expect(declared.subtracting(rows).subtracting(noRow.keys).sorted() == [], "a setting with no row")
    #expect(Set(noRow.keys).intersection(rows).sorted() == [], "a row now: take it off the list")
}

@MainActor @Test func aGroupOfHiddenRowsShowsOnlyWhenItsOwnViewDoesTheSetting() {
    func row(_ key: String, group: String) -> SettingSpec {
        SettingSpec(key: key, title: key, type: .boolean, group: group, hidden: true)
    }
    let shown = SettingsSection(
        id: "s", title: "S", icon: "", specs: [row("a", group: "Picked"), row("b", group: "Gone")],
        previews: ["Picked": { AnyView(EmptyView()) }])
    #expect(shown.groups.map(\.0) == ["Picked"])   // its list stands for the rows; "Gone" has nothing to show
    #expect(shown.groups.first?.1.isEmpty == true)
}

/// In a card where a row has a tile, a row without one keeps the tile's room, so every title starts in one column
/// (Notifications' first card); a card with no tiles stays as it was. Rows of one title, measured as drawn.
@MainActor @Test(arguments: [(true, false, 0), (false, true, 0), (false, false, -(Metrics.iconMenu + Metrics.gap))])
func aCardsTitlesStartInOneColumn(tile: Bool, tiled: Bool, shift: CGFloat) {
    let (m, sections) = allSections()
    let notifications = sections.first { $0.id == "notifications" }?.groups.first?.1 ?? []
    #expect(SettingRow.tiled(notifications) && notifications.contains { $0.icon == nil })
    #expect(!SettingRow.tiled([SettingSpec(key: "a", title: "A", type: .boolean)]))
    func width(_ spec: SettingSpec, tiled: Bool) -> CGFloat {
        NSHostingView(rootView: SettingRow(spec: spec, tiled: tiled).environment(m)).fittingSize.width
    }
    let plain = SettingSpec(key: "test.row", title: "Hold finished agents while you type", type: .boolean)
    var tiledRow = plain
    tiledRow.icon = ("bell", .systemBlue)
    #expect(width(tile ? tiledRow : plain, tiled: tiled) - width(tiledRow, tiled: true) == shift)
}

/// Settings › General shows Full Disk Access only while kelpd says it's off, naming the app macOS asks about.
@MainActor
@Test(arguments: [
    ("Kelp", false, "Off for Kelp: its terminals can’t open folders macOS protects."),
    ("kelpd", false, "Off for kelpd: its terminals can’t open folders macOS protects."), ("Kelp", true, nil)
])
func theDiskAccessRowShowsOnlyWhileItIsOff(app: String, granted: Bool, line: String?) {
    #expect(GeneralSettings.diskLine(DaemonDiskAccess.Result(app: app, granted: granted)) == line)
}

/// A change fades only when rows wait for it: "When an agent needs you" brings "Remind if an agent still waits" and
/// fades; a value no row waits for (the theme) changes at once, as it did.
@MainActor
@Test(arguments: [
    (SettingKeys.onWaiting.key, true), (SettingKeys.dockStrip.key, true), (SettingKeys.theme.key, false),
    (SettingKeys.remindAfter.key, false)
])
func onlyAChangeOtherRowsWaitForFades(key: String, fades: Bool) {
    #expect(SettingRow.isParent(key, in: allSections().1) == fades)
}
