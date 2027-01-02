import Core
import Foundation
import Sparkle
import TestSupport
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

@MainActor private func updates() throws -> Updates { Updates(defaults: try #require(preferences())) }

/// A download offers itself once it's on disk, and the click is what installs it.
@MainActor @Test func aReadyUpdateInstallsOnTheClick() async throws {
    let u = try updates(), app = AppModel(builtins: Builtins.tested)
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

/// The user asked: they hear that it downloads, hear it again when they ask again, and hear that it's ready. Sparkle
/// itself does nothing when asked again.
@MainActor @Test func whoeverAsksIsToldAllTheWay() throws {
    let u = try updates(), coming = Updates.Coming(version: "9.9.0", size: 132_000_000)
    let ready = Updates.Ready(version: "9.9.0", notes: nil)
    var told: [Updates.Answer] = []
    u.tell = { told.append($0) }
    u.check()
    u.found(true, downloads: true)
    u.downloading(coming)
    u.check()
    u.arrived(ready) {}
    #expect(u.coming == nil)
    u.check()
    #expect(told == [.downloading(coming), .downloading(coming), .ready(ready), .ready(ready)])
}

/// An update nobody asked for comes and fails quietly, and asking while it downloads is asking for it.
@MainActor @Test func anUpdateNobodyAskedForIsQuiet() throws {
    let u = try updates(), coming = Updates.Coming(version: "9.9.0", size: 1)
    var told: [Updates.Answer] = []
    u.tell = { told.append($0) }
    u.found(true, downloads: true)
    u.downloading(coming)
    #expect(!u.finished("The network connection was lost.") && told.isEmpty)
    u.found(true, downloads: true)
    u.downloading(coming)
    u.check()
    #expect(!u.finished("The network connection was lost."))
    #expect(told == [.downloading(coming), .failed("The network connection was lost.", updating: true)])
}

/// An installer that fails after the click takes the offer back and says why, and the next quit asks as usual.
@MainActor @Test func aFailedInstallTakesTheOfferBack() async throws {
    let u = try updates(), app = AppModel(builtins: Builtins.tested)
    var told: [Updates.Answer] = []
    u.tell = { told.append($0) }
    u.arrived(.init(version: "9.9.0", notes: nil)) {}
    await u.install(app)
    #expect(!u.finished("No."))
    #expect(u.ready == nil && !Quitting.isChosen && told == [.failed("No.", updating: true)])
}

/// Where Sparkle's window offers or installs the update, no banner does too.
@MainActor @Test func sparklesWindowSpeaksAlone() throws {
    let u = try updates()
    var told: [Updates.Answer] = []
    u.tell = { told.append($0) }
    u.check()   // background downloads are off
    u.found(true, downloads: false)
    #expect(u.finished(nil))
    u.check()   // downloaded, then found again by the window that asks for a password
    u.found(true, downloads: true)
    u.downloading(.init(version: "9.9.0", size: 1))
    u.found(true, downloads: true)
    #expect(!u.finished("No.") && told.count == 1)
}

/// A quit loses the download. Without Sparkle's date of its last check the next launch starts over, not a day later.
@MainActor @Test func aDownloadCutShortStartsOverAtTheNextLaunch() throws {
    let defaults = try #require(preferences())
    defaults.set(Date(), forKey: "SULastCheckTime")
    Updates(defaults: defaults).downloading(.init(version: "9.9.0", size: 1))
    #expect(defaults.object(forKey: "SULastCheckTime") == nil)
}

/// A failure says its cause and what to do. No update, and a cancelled one, are no failures.
@Test func aFailureSaysWhatToDo() {
    func error(_ code: SUError, _ info: [String: Any]) -> NSError {
        NSError(domain: SUSparkleErrorDomain, code: Int(code.rawValue), userInfo: info)
    }
    let offline = NSError(domain: NSURLErrorDomain, code: -1009, userInfo: [NSLocalizedDescriptionKey: "Offline."])
    #expect(
        Updates.reason(error(.downloadError, [NSLocalizedDescriptionKey: "Later.", NSUnderlyingErrorKey: offline]))
            == "Offline.")
    #expect(
        Updates.reason(
            error(
                .runningTranslocated,
                [NSLocalizedDescriptionKey: "Can’t.", NSLocalizedRecoverySuggestionErrorKey: "Move it."]))
            == "Can’t. Move it.")
    #expect(Updates.reason(error(.noUpdateError, [:])) == nil)
    #expect(Updates.reason(error(.installationCanceledError, [:])) == nil)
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
