import Foundation
import ServiceManagement

/// Kelp's background item (System Settings › General › Login Items & Extensions). When an app quits, macOS ends what
/// it started, which for Kelp is kelpd and every agent, on a quit or an update. That happens unless Background Task
/// Management lets the app run in the background (loginwindow logs "not allowed by BTM so terminating its
/// subordinates"). The item gives Kelp a switch there and tells Kelp whether it's on.
enum BackgroundItem {
    /// The label of Resources/dev.kelp.kelpd.plist, which sits in Contents/Library/LaunchAgents. Kelp Beta and Kelp Dev
    /// get copies under labels that follow their bundle ids (dev.kelp.app.beta → dev.kelp.kelpd.beta), as
    /// scripts/bundle.sh names them.
    static let label = "dev.kelp.kelpd" + (Bundle.main.bundleIdentifier ?? "").dropFirst("dev.kelp.app".count)
    private static var service: SMAppService { .agent(plistName: label + ".plist") }
    static var bundled: Bool { Bundle.main.bundleURL.pathExtension == "app" }
    /// Whether Settings › General shows the Background rows that need the bundled app. A debug build's snapshot asks
    /// for them with KELP_SNAPSHOT_BACKGROUND=1: outside a bundle they only read, and nothing is registered.
    static var rowsShown: Bool {
        #if DEBUG
            if ProcessInfo.processInfo.environment["KELP_SNAPSHOT_BACKGROUND"] != nil { return true }
        #endif
        return bundled
    }

    /// Registers the item once. If the user turned it off in System Settings, it stays off, and the app says once per
    /// launch what that costs. This runs off the main thread, because each `status` waits for the system while the
    /// window is still empty at launch.
    @MainActor static func register() {
        guard bundled else { return }
        Task {
            let waiting = await Task.detached(priority: .utility) { () -> Bool in
                let item = service
                if [.notRegistered, .notFound].contains(item.status) {
                    do { try item.register() } catch {
                        NSLog("Kelp: the background service couldn't be added to Login Items: \(error)")
                    }
                }
                return item.status == .requiresApproval
            }.value
            guard waiting, !told else { return }
            told = true
            Banner.show(
                String(
                    localized:
                        "Kelp isn’t allowed to run in the background: quitting or updating it ends running agents."),
                action: (String(localized: "Open Login Items"), { SMAppService.openSystemSettingsLoginItems() }))
        }
    }
    @MainActor private static var told = false

    /// Whether macOS would end what Kelp started when Kelp quits.
    static var blocked: Bool {
        get async {
            bundled ? await Task.detached(priority: .utility) { service.status == .requiresApproval }.value : false
        }
    }
    static func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// Open Kelp at login (Settings › General): Kelp itself as a login item, `SMAppService.mainApp`, off until turned on.
/// A test puts a stand-in in `service`, so it never registers the app it runs in.
@MainActor
enum LoginItem {
    struct Service: Sendable {
        var status: @Sendable () -> SMAppService.Status
        var set: @Sendable (Bool) throws -> Void
    }
    static var service = Service(
        status: {
            #if DEBUG   // a snapshot's scene: KELP_SNAPSHOT_BACKGROUND=waiting
                if ProcessInfo.processInfo.environment["KELP_SNAPSHOT_BACKGROUND"] == "waiting" {
                    return .requiresApproval
                }
            #endif
            return SMAppService.mainApp.status
        },
        set: { on in
            guard BackgroundItem.bundled else { return }   // a build run from .build is never a login item
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        })

    /// Where Open Kelp at login stands, read off the main thread, because `status` waits for the system.
    static var status: SMAppService.Status {
        get async {
            let service = self.service
            return await Task.detached(priority: .utility) { service.status() }.value
        }
    }

    /// Turns it on or off and returns where it stands now. When macOS refuses, it stays as it was and a banner says
    /// why, with the way to Login Items.
    static func set(_ on: Bool) async -> SMAppService.Status {
        let service = self.service
        do {
            try await Task.detached(priority: .userInitiated) { try service.set(on) }.value
        } catch {
            Banner.show(
                String(localized: "Login Items didn’t take the change: \(error.localizedDescription)"), style: .error,
                action: (String(localized: "Open Login Items"), { SMAppService.openSystemSettingsLoginItems() }))
        }
        return await status
    }
}

extension SMAppService.Status {
    /// Whether the switch shows on: turned on, or turned on and waiting for your approval in Login Items, which a
    /// line under it says.
    var isOn: Bool { self == .enabled || self == .requiresApproval }
}
