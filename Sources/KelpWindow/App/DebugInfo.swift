import Core
import DesignKit
import Foundation
@_spi(Window) import KelpKit

/// Help › Copy Debug Info: one block for a bug report, with the app's and kelpd's versions, macOS, and each agent CLI
/// on this Mac with its version. The agents are asked for their versions only when the item is chosen.
@MainActor enum DebugInfo {
    static func copy(_ app: AppModel) {
        Task {
            let kelpd = await app.quiet(DaemonInfo())?.version
            // Limit: agents.versions also asks npm for each agent's newest version, so the copy can wait some seconds.
            let agents = await app.quiet(AgentsVersions(), timeout: 60) ?? []
            copyText(text(kelpd: kelpd, agents: agents))
            Banner.show(String(localized: "Debug info copied"))
        }
    }

    /// The block: a line each for Kelp, kelpd, macOS and every agent found, as "claude 2.1.3".
    static func text(
        app: String = GeneralSettings.name, kelpd: String?, agents: [AgentsVersions.Item],
        macOS: String = ProcessInfo.processInfo.operatingSystemVersionString
    ) -> String {
        let system = macOS.replacingOccurrences(of: "Version ", with: "").replacingOccurrences(of: "Build ", with: "")
        let lines =
            [app, "kelpd \(kelpd ?? "(version unknown)")", "macOS \(system)"]
            + agents.sorted { $0.id < $1.id }.map { "\($0.id) \($0.version ?? "(version unknown)")" }
        return lines.joined(separator: "\n")
    }
}
