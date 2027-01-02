import Foundation
import Testing

// How the app starts sessions and runs URIs: ArchitectureTests' scans, kept apart for its length.

/// A session the app starts is asked at its terminal's size (`SessionStarter`, else `workbench.sized`): the first screen
/// drawn for another width leaves zsh's stray "%" line. So is a run (a project's command, a .kelp.yaml one). It joins
/// the list through `upsert`: its event may come first.
@Test func theAppStartsSessionsSizedAndOnce() throws {
    let unsized = try matches(#"(?<!sized\(\s{0,40})\b(?:SessionCreate|ScriptsRun|RunStart)\("#, in: appDirs)
        .filter { !$0.hasPrefix("Sources/KelpKit/SessionStarter.swift:") }
    #expect(unsized == [], "a session asked without its size: \(unsized)")
    let appended = try matches(#"\bsessions\.append\("#, in: appDirs)
        .filter { !$0.hasPrefix("Sources/KelpKit/Model/AppModel.swift:") }
    #expect(appended == [], "a session added beside upsert: \(appended)")
}

/// `workbench.open` takes links from forges and trackers, so it only shows things. What runs a `terminal:` or `agent:` URI has
/// a name of its own and these callers, each with a URI Kelp made or a person asked for; data from elsewhere is never among them.
@Test func onlyKelpsOwnURIsRunAnything() throws {
    let callers = Set(try matches(#"\.runURI\("#, in: appDirs).map { String($0.split(separator: ":")[0]) })
    #expect(
        callers == [
            "Sources/KelpWindow/DevAids/DevAids.swift", "Sources/KelpKit/Editor/EditorArea.swift",
            "Sources/KelpKit/Extensions/ExtActions.swift",
            "Sources/KelpKit/QuickOpen/QuickOpenTmux.swift", "Sources/KelpKit/Shell/EditorHost.swift",
            "Sources/KelpKit/Shell/KelpLinks.swift", "Sources/KelpKit/Shell/WorkbenchTabs.swift"
        ])
}

/// Finder lists Kelp under Open With for a text file (a file opens in a Mini window), but never makes Kelp a file's
/// default app on its own: the text type's rank is Alternate. A rank of None hides Kelp from Open With.
@Test func finderOffersKelpForTextFilesButNeverAsTheDefault() throws {
    let plist =
        try PropertyListSerialization.propertyList(
            from: Data(contentsOf: root.appendingPathComponent("Resources/Info.plist")), format: nil) as? [String: Any]
    let types = plist?["CFBundleDocumentTypes"] as? [[String: Any]] ?? []
    let text = try #require(types.first { ($0["LSItemContentTypes"] as? [String])?.contains("public.text") == true })
    #expect(text["LSHandlerRank"] as? String == "Alternate")
}

/// A program in a terminal that asks for something private gets macOS's question, not a refusal without a word: the
/// app says why in its Info.plist, and under the hardened runtime both the app and kelpd, which runs the programs, may
/// ask. One row per thing asked for: its usage key and the entitlement that lets it be asked (reminders come under
/// calendars).
@Test(arguments: [
    ("NSMicrophoneUsageDescription", "device.audio-input"),
    ("NSCameraUsageDescription", "device.camera"),
    ("NSAppleEventsUsageDescription", "automation.apple-events"),
    ("NSCalendarsFullAccessUsageDescription", "personal-information.calendars"),
    ("NSRemindersFullAccessUsageDescription", "personal-information.calendars"),
    ("NSContactsUsageDescription", "personal-information.addressbook"),
    ("NSPhotoLibraryUsageDescription", "personal-information.photos-library")
])
func aProgramInATerminalMayAsk(usage: String, entitlement: String) throws {
    func plist(_ name: String) throws -> [String: Any] {
        try PropertyListSerialization.propertyList(
            from: Data(contentsOf: root.appendingPathComponent("Resources/" + name)), format: nil) as? [String: Any]
            ?? [:]
    }
    #expect((try plist("Info.plist")[usage] as? String)?.contains("program") == true)
    for file in ["Kelp.entitlements", "Kelpd.entitlements"] {
        #expect(try plist(file)["com.apple.security." + entitlement] as? Bool == true, "\(file) lacks \(entitlement)")
    }
}

/// A scroll view, or the view it scrolls, that overrides `scrollWheel` loses AppKit's responsive scrolling: the sidebar
/// and the tab strip scrolled in steps until theirs read the wheel with an event monitor instead. Only these override
/// it, and none is scrolled: a list as tall as its rows that hands the wheel to its page (`StillScrollView`), what stands
/// over a page that didn't open and hands it to that page, the agent strip's row in its panel, a motion's timeline, a
/// page at work in a chat, which hands it on when all of it is in sight.
@Test func noScrollViewReadsTheWheelItself() throws {
    let found = try matches(#"override (?:open |public )?func scrollWheel"#, in: appDirs + ["Sources/DesignKit"])
        .map { $0.split(separator: ":")[0] }
    #expect(
        Set(found) == [
            "Sources/DesignKit/SectionList.swift", "Sources/Builtins/Agents/Strip/AgentStripViews.swift",
            "Sources/Builtins/Files/Artifacts/MotionTimeline.swift", "Sources/Builtins/Browser/PageTrouble.swift",
            "Sources/Builtins/Files/Artifacts/PageInChat.swift"
        ], "\(found)")
}
