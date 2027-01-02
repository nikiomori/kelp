import Core
import DesignKit
import ServiceManagement
import SwiftUI

/// Settings › General, under Language: how Kelp updates itself, whether its agents outlive a quit (through the
/// background service, which macOS allows in Login Items), and the kinds of link to another app that open without
/// asking, each removable. It keeps what the Kelp menu and a banner say where the settings are.
@_spi(Window) public struct GeneralSettings: View {
    @Environment(AppModel.self) private var app
    @State private var checks = false
    @State private var downloads = false
    @State private var blocked: Bool?
    @State private var atLogin = SMAppService.Status.notRegistered
    @State private var disk: DaemonDiskAccess.Result?

    /// The app's name and version, such as "Kelp 0.9.0 (10)". A build run from .build has no version, only its name.
    package nonisolated static let name: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let version = info["CFBundleShortVersionString"] as? String else { return "Kelp" }
        return (info["CFBundleVersion"] as? String).map { "Kelp \(version) (\($0))" } ?? "Kelp \(version)"
    }()

    public var body: some View {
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
                        Self.note(Text("Waiting for your approval in Login Items."))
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
                        Self.note(Text("Off in Login Items: quitting or updating Kelp ends them."))
                    }
                }
                .task { blocked = await BackgroundItem.blocked }
            }
            // Shown only while it's off, as the line above: nothing to do while it's on.
            if let disk, let line = Self.diskLine(disk) {
                LabeledContent {
                    Button("Open Full Disk Access") { Self.openDiskAccess() }
                } label: {
                    Self.row(
                        "lock.fill", 0x007AFF, Text("Full Disk Access"),
                        help: String(localized: "If \(disk.app) isn’t in the list, add it with +."))
                    Self.note(Text(verbatim: line))
                }
            }
            LabeledContent {
                Button("Restart…") { app.extensions.run("workbench.restartService") }
            } label: {
                Self.row(
                    "arrow.clockwise", 0x8E8E93, Text("Background service"),
                    help: String(localized: "Runs the agents and terminals. Restarting keeps them when it can."))
            }
            // Read again on coming back to Kelp, so the row goes once access was given in System Settings.
            .task { disk = await Self.diskAccess(app) }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { disk = await Self.diskAccess(app) }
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

    /// The line under Full Disk Access while macOS keeps kelpd's programs out of the folders it protects, naming the
    /// app it asks about; nil while access is on, and then there is no row.
    static func diskLine(_ access: DaemonDiskAccess.Result) -> String? {
        access.granted
            ? nil : String(localized: "Off for \(access.app): its terminals can’t open folders macOS protects.")
    }

    /// What kelpd says of Full Disk Access; nil when it doesn't answer. A debug build's snapshot gets it off with
    /// KELP_SNAPSHOT_DISK=off.
    private static func diskAccess(_ app: AppModel) async -> DaemonDiskAccess.Result? {
        #if DEBUG
            if ProcessInfo.processInfo.environment["KELP_SNAPSHOT_DISK"] == "off" {
                return DaemonDiskAccess.Result(app: "Kelp", granted: false)
            }
        #endif
        return await app.quiet(DaemonDiskAccess())
    }

    /// Opens Privacy & Security › Full Disk Access in System Settings. Kelp only shows the list; it changes nothing.
    private static func openDiskAccess() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else {
            return
        }
        PreviewLinks.openOutside(url)
    }

    /// A row's title as the generated rows show it (`SettingRow`), with its tile and the rest of the help behind a ⓘ.
    static func row(_ symbol: String, _ tint: Int, _ title: Text, help: String? = nil) -> some View {
        HStack(spacing: Metrics.gap) {
            SettingsIcon(symbol: symbol, tint: NSColor(hex: tint))
            title
            if let help { HelpMark(text: help) }
        }
    }

    /// What needs doing about a row, under its title: it starts where the title does, past the tile.
    static func note(_ words: Text) -> some View {
        words.foregroundStyle(Color.textOrange).padding(.leading, Metrics.iconMenu + Metrics.gap)
    }
}
