import Core
import DesignKit
import ServiceManagement
import SwiftUI

/// Settings › General, under Language: how Kelp updates itself, whether its agents outlive a quit (through the
/// background service, which macOS allows in Login Items), and the kinds of link to another app that open without
/// asking, each removable. It keeps what the Kelp menu and a banner say where the settings are.
struct GeneralSettings: View {
    @Environment(AppModel.self) private var app
    @State private var checks = false
    @State private var downloads = false
    @State private var blocked: Bool?
    @State private var atLogin = SMAppService.Status.notRegistered

    /// The app's name and version, such as "Kelp 0.9.0 (10)". A build run from .build has no version, only its name.
    static let name: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let version = info["CFBundleShortVersionString"] as? String else { return "Kelp" }
        return (info["CFBundleVersion"] as? String).map { "Kelp \(version) (\($0))" } ?? "Kelp \(version)"
    }()

    var body: some View {
        TitledSection("Updates") {
            if let controller = app.updates.controller {
                Toggle(
                    isOn: Binding(
                        get: { checks },
                        set: {
                            checks = $0
                            controller.updater.automaticallyChecksForUpdates = $0
                        })
                ) { Self.row("arrow.down.circle.fill", 0x007AFF, Text("Check for updates automatically")) }
                Toggle(
                    isOn: Binding(
                        get: { downloads },
                        set: {
                            downloads = $0
                            controller.updater.automaticallyDownloadsUpdates = $0
                        })
                ) {
                    Self.row(
                        "tray.and.arrow.down.fill", 0x34C759, Text("Download them in the background"),
                        help: String(localized: "A pill over the sidebar says when one is ready; a quit installs it."))
                }
                .disabled(!checks)
                LabeledContent {
                    Button("Check Now") { app.updates.check() }
                } label: {
                    Self.row("shippingbox.fill", 0x8E8E93, Text(verbatim: Self.name))
                }
            } else {
                LabeledContent {
                    Text("This build doesn’t update itself.").foregroundStyle(.secondary)
                } label: {
                    Self.row("shippingbox.fill", 0x8E8E93, Text(verbatim: Self.name))
                }
            }
        }
        .onAppear {
            checks = app.updates.controller?.updater.automaticallyChecksForUpdates ?? false
            downloads = app.updates.controller?.updater.automaticallyDownloadsUpdates ?? false
        }
        TitledSection("Background") {
            if BackgroundItem.rowsShown {
                Toggle(
                    isOn: Binding(
                        get: { atLogin.isOn },
                        set: { on in
                            atLogin = on ? .enabled : .notRegistered
                            Task { atLogin = await LoginItem.set(on) }
                        })
                ) {
                    Self.row(
                        "power", 0x007AFF, Text("Open Kelp at login"),
                        help: String(
                            localized: "After a restart, banners and the Dock say at once when an agent needs you."))
                    // On, but macOS waits for you: Open Login Items is on the next row. It goes once you approve.
                    if atLogin == .requiresApproval {
                        Text("Waiting for your approval in Login Items.").foregroundStyle(Color.textOrange)
                    }
                }
                .task { atLogin = await LoginItem.status }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    Task { atLogin = await LoginItem.status }   // back from System Settings
                }
                LabeledContent {
                    Button("Open Login Items") { BackgroundItem.openSettings() }
                } label: {
                    Self.row(
                        "moon.fill", 0x5856D6, Text("Agents keep running when Kelp quits"),
                        help: String(localized: "Kelp’s background service runs them; macOS allows it in Login Items."))
                    // Shown only when it's off, so the one state that needs action stays in view.
                    if blocked == true {
                        Text("Off in Login Items: quitting or updating Kelp ends them.").foregroundStyle(
                            Color.textOrange)
                    }
                }
                .task { blocked = await BackgroundItem.blocked }
            }
            LabeledContent {
                Button("Restart…") { app.extensions.run("workbench.restartService") }
            } label: {
                Self.row(
                    "arrow.clockwise", 0x8E8E93, Text("Background service"),
                    help: String(localized: "Runs the agents and terminals. Restarting keeps them when it can."))
            }
        }
        let links = app.settings[SettingKeys.appLinks]
        if !links.isEmpty {
            TitledSection("Links that open other apps") {
                ForEach(links, id: \.self) { kind in
                    LabeledContent {
                        Button("Remove") { app.settings.set(SettingKeys.appLinks, links.filter { $0 != kind }) }
                    } label: {
                        Text(verbatim: kind + "://")
                        if let name = URL(string: kind + "://").flatMap({ PreviewLinks.appName($0) }) {
                            Text("Opens in \(name) without asking").font(.ui(TextSize.caption))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    /// A row's title as the generated rows show it (`SettingRow`), with its tile and the rest of the help behind a ⓘ.
    private static func row(_ symbol: String, _ tint: Int, _ title: Text, help: String? = nil) -> some View {
        HStack(spacing: Metrics.gap) {
            SettingsIcon(symbol: symbol, tint: NSColor(hex: tint))
            title
            if let help { HelpMark(text: help) }
        }
    }
}
