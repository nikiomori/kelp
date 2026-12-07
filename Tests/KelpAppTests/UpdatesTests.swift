import Core
import Foundation
import Testing

@testable import KelpApp
@testable import KelpKit

@MainActor private func updates() throws -> Updates {
    let suite = "updates-\(UUID().uuidString)"
    return Updates(defaults: try #require(UserDefaults(suiteName: suite)))
}

/// A download offers itself once it's on disk, and the click is what installs it.
@MainActor @Test func aReadyUpdateInstallsOnTheClick() async throws {
    let u = try updates(), app = AppModel(builtins: Builtins.all)
    var installs = 0
    u.arrived(.init(version: "9.9.0", notes: nil)) { installs += 1 }
    #expect(u.ready?.version == "9.9.0" && installs == 0)
    await u.install(app)
    await u.install(app)   // again after a quit that unsaved files cancelled
    #expect(installs == 2)
}

/// The launch that is the update says so once; another version's launch keeps quiet.
@MainActor @Test func theUpdatedLaunchSaysSoOnce() throws {
    let u = try updates()
    let notes = try #require(URL(string: "https://example.com/notes"))
    u.arrived(.init(version: "9.9.0", notes: notes)) {}
    #expect(u.installed(current: "9.8.0") == nil)
    #expect(u.installed(current: "9.9.0") == .init(version: "9.9.0", notes: notes))
    #expect(u.installed(current: "9.9.0") == nil)
}

/// A check the user asked for answers in a banner's words: up to date with the version running, or the version that is
/// downloading.
@MainActor
@Test(
    arguments: [
        (nil, "0.22.0", "Kelp is up to date: 0.22.0 is the newest."),
        ("0.23.0", "0.22.0", "Kelp 0.23.0 is downloading. The pill says when it’s ready.")
    ] as [(String?, String, String)])
func aCheckTheUserAskedForAnswersInWords(found: String?, current: String, says: String) {
    #expect(Updates.answer(found: found, current: current) == says)
}

/// Copy Debug Info is one block for a bug report: Kelp, kelpd, macOS, then each agent found by name; what isn't known
/// says so.
@MainActor
@Test(
    arguments: [
        (
            "0.22.0 (220)",
            [
                AgentsVersions.Item(id: "codex", version: "0.60.1", latest: nil),
                AgentsVersions.Item(id: "claude", version: "2.1.3", latest: "2.1.4")
            ],
            "Kelp 0.22.0 (220)\nkelpd 0.22.0 (220)\nmacOS 26.2 (25C56)\nclaude 2.1.3\ncodex 0.60.1"
        ),
        (
            nil, [AgentsVersions.Item(id: "gemini", version: nil, latest: nil)],
            "Kelp 0.22.0 (220)\nkelpd (version unknown)\nmacOS 26.2 (25C56)\ngemini (version unknown)"
        )
    ] as [(String?, [AgentsVersions.Item], String)])
func debugInfoIsOneBlock(kelpd: String?, agents: [AgentsVersions.Item], block: String) {
    let text = DebugInfo.text(
        app: "Kelp 0.22.0 (220)", kelpd: kelpd, agents: agents, macOS: "Version 26.2 (Build 25C56)")
    #expect(text == block)
}
