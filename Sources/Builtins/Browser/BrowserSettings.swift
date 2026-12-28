import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WebKit

extension Builtins {
    /// Settings › Browser: search, translation, the Mac's browser, extensions, when hidden pages sleep, saved
    /// passwords, agents' access to sites, and site data.
    static func browserSettings(_ app: AppModel) -> SettingsSection {
        SettingsSection(
            id: "browser", title: "Browser", icon: "safari",
            specs: [
                s(
                    SettingKeys.search, "Search with", .enum, "For words typed in the address bar.",
                    options: SearchEngine.allCases.map(\.rawValue),
                    labels: Dictionary(uniqueKeysWithValues: SearchEngine.allCases.map { ($0.rawValue, $0.name) })),
                s(
                    SettingKeys.suggest, "Suggest searches", .boolean,
                    "What you type goes to the search engine as you type it. Never from a private tab."),
                s(
                    SettingKeys.smallWindow, "Links from other apps in a small window", .boolean,
                    "To read and close; ⌘O makes it a tab. A site with a space of its own opens there."),
                s(
                    SettingKeys.translateInto, "Translate pages into", .enum,
                    "A page in a language you don’t use has a button for it. macOS translates on this Mac.",
                    choices: SettingChoices(
                        options: { ["auto"] + BrowserSettings.languages },
                        name: {
                            $0 == "auto" ? String(localized: "This Mac’s Language") : PageTranslation.name($0)
                        })),
                s(
                    SettingKeys.floatVideo, "Float the video you’re watching", .boolean,
                    "When you go to another tab or to the agents. It comes back to its page when you do."),
                s(
                    SettingKeys.sleepPages, "Put hidden pages to sleep", .number,
                    "Their memory goes back; a click opens them as they were.",
                    help:
                        "Not the last two, nor a page that plays, downloads, holds typed text or has an agent.",
                    options: ["0", "1", "5", "15", "60"],
                    labels: [
                        "0": String(localized: "Never"), "1": String(localized: "After 1 Minute"),
                        "5": String(localized: "After 5 Minutes"), "15": String(localized: "After 15 Minutes"),
                        "60": String(localized: "After 1 Hour")
                    ]),
                s(
                    SettingKeys.bigPage, "Say when a page grows past", .number,
                    "Only beside an agent: a line under its address, with Open Again. Kelp never closes it.",
                    options: ["0", "1", "2", "4"],
                    labels: [
                        "0": String(localized: "Never"), "1": bytes(1 << 30), "2": bytes(2 << 30), "4": bytes(4 << 30)
                    ])
            ],
            custom: { AnyView(BrowserSettings(app: app)) },
            keywords: [
                "Default Browser", "Downloads", "History", "Extensions", "Add-ons", "Translate", "Memory", "Sleep",
                "Saved Passwords", "Password Tags", "Password", "Login", "Cookies", "Sign Out",
                "Your login for agents", "--shared", "Password Managers", "Bitwarden"
            ],
            order: 74)
    }
}

/// The sites where agents use the user's login from Kelp's browser (`AgentSites`), each with the chat it was first
/// allowed for and when. Remove takes one away; the user stays signed in there. Sign Out of All Sites empties Kelp's
/// browser, for the user too.
struct BrowserSettings: View {
    let app: AppModel

    static let languages = [
        "ar", "de", "en", "es", "fr", "hi", "id", "it", "ja", "ko", "nl", "pl", "pt", "ru", "th", "tr", "uk", "vi",
        "zh-Hans", "zh-Hant"
    ]

    var body: some View {
        let entries = AgentSites.entries(app.settings[SettingKeys.agentSites])
        let profile = app.profile(ofWorkspace: app.workbench.workspaceId)
        let store = PasswordBook.store(of: app.workbench.workspaceId, app)
        BrowsingSettings(app: app)
        ExtensionSettings(app: app)
        BrowserPasswordSettings(app: app, store: store, profileName: profile.ownBrowser ? profile.name : nil)
            .id(store)   // Don't carry rows between stores.
        ManagerSettings(app: app)
        TitledSection("Your login for agents") {
            Text("On these sites agents use your login from Kelp’s browser; elsewhere they get a page of their own.")
                .foregroundStyle(.secondary)
            if entries.isEmpty {
                EmptyState(String(localized: "No Sites Yet"), symbol: "person.badge.key", lifted: false) {
                    Text("When an agent needs your login on a site, its row asks you.")
                }
            }
            ForEach(entries, id: \.site) { entry in
                LabeledContent {
                    Button("Remove") { remove(entry.site) }
                } label: {
                    Text(verbatim: entry.site)
                    Text(Self.allowed(entry)).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                }
            }
        }
        TitledSection("Kelp’s browser") {
            LabeledContent {
                Button("Sign Out of All Sites…") { Task { await signOut() } }
            } label: {
                Text("Cookies and site data")
                Text("Your logins in Kelp’s browser, yours and the ones agents use.")
                    .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            }
        }
    }

    /// "Allowed for “read x posts” · Nov 27".
    static func allowed(_ entry: AgentSites.Entry) -> String {
        let day = entry.at.formatted(date: .abbreviated, time: .omitted)
        return entry.chat.isEmpty
            ? String(localized: "Allowed \(day)") : String(localized: "Allowed for “\(entry.chat)” · \(day)")
    }

    private func remove(_ site: String) {
        Task { await app.call(SettingsAgentSite(site: site)) }
    }

    private func signOut() async {
        guard
            await confirm(
                String(localized: "Sign out of all sites in Kelp’s browser?"),
                detail: String(
                    localized: "Its cookies and site data go, for you and for agents. Kelp’s own pages stay."),
                action: String(localized: "Sign Out"), destructive: true)
        else { return }
        await Self.signOutEverywhere()
    }

    /// Removes the cookies and site data of the store every profile shares and of each profile's own.
    static func signOutEverywhere() async {
        let own = await WKWebsiteDataStore.allDataStoreIdentifiers.map { WKWebsiteDataStore(forIdentifier: $0) }
        for store in [WKWebsiteDataStore.default()] + own {
            await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            await BrowserTab.signIns(in: store) { try await $0.signedOut { _ in true } }
        }
    }
}
