import Agents
import AppKit
import Core
import Foundation
import Observation
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import Daemon
@testable import KelpKit

// A goal from the page's field to the user's OK: the page in its window, over a daemon of the test's own.

/// Agents Overview's page over `rig`'s daemon. Every agent there is `cat`, the manager and the tasks' ones alike, and a
/// turn of theirs ends when the test says so.
@MainActor private struct GoalPage {
    let rig: AppRig, main: MainWindowController, tab: OverviewTab
    /// What stands under Needs You.
    var needs: [String] { OverviewNeed.all(rig.app).map(\.id) }

    init(_ rig: AppRig) async throws {
        var fake = AgentManifest(id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "cat"])
        fake.quietSeconds = 3600
        try AgentManifest.saveOverride(fake, dir: Paths.agents(in: rig.root))
        // The page watches the plans' limits, and to read them the daemon would start the Codex it finds on this Mac.
        for (key, value) in [
            (SettingKeys.readPlans.key, false), (SettingKeys.overviewTalk.key, "everywhere"),
            (SettingKeys.overviewAgent.key, "fake"), (SettingKeys.defaultAgent.key, "fake")
        ] as [(String, JSONValue)] {
            _ = try await rig.client.call(SettingsSet(key: key, value: value))
        }
        await rig.app.settings.load()
        rig.app.extensions.reload()
        let main = MainWindowController(app: rig.app)
        main.window?.setFrameAutosaveName("")
        main.window?.setContentSize(NSSize(width: 1440, height: 900))
        rig.app.workbench.show(workspace: rig.workspace.id)
        rig.app.workbench.open("overview:")
        let tab = try #require(main.editors.page as? OverviewTab)
        (self.rig, self.main, self.tab) = (rig, main, tab)
    }

    /// A goal that the manager has split into three tasks, with a question, and whose plan is on the stage.
    func planned() async throws -> TaskTree {
        let client = rig.client
        let id = try await client.call(TreeNew(repoId: rig.project.id, words: "The best tide chart is a dial")).id
        let manager = try #require(try rig.daemon.store.overviewSession())
        try await waitFor(10) {
            try await client.call(SessionRead(id: manager.id)).contains(String(id.prefix(8)))
        }
        for (task, title, needs) in [
            ("dial", "Dial", []), ("night", "Night", ["dial"]), ("sound", "Sound", [])
        ] as [(String, String, [String])] {
            _ = try await client.call(
                TreePut(id: id, task: task, title: title, words: "Build it.", done: "It shows.", needs: needs))
        }
        let goal = try await client.call(
            TreeAsk(id: id, text: "Dark blue or black?", choices: ["Dark blue", "Black"], holds: ["night"]))
        _ = try await client.call(SessionHook(id: manager.id, event: "done"))   // a plan is shown once it is whole
        #expect(
            try await waitFor(10) {
                needs == [id] && tab.place.chosen == id && rig.app.trees.first?.revision == goal.revision
            })
        tab.focus()
        return goal
    }

    /// The first text or button on the page that says `words`.
    func find(_ words: String) -> NSObject? {
        main.window?.contentView?.layoutSubtreeIfNeeded()
        return tab.view.subviews.flatMap { spoken(in: $0) }.first { element in
            // A text's words are its value, a button's are its label.
            ["accessibilityLabel", "accessibilityValue"].contains {
                (element.value(forKey: $0) as? String)?.contains(words) == true
            }
        }
    }

    /// Presses the button that says `words`, once it is there.
    func press(_ words: String) async throws {
        try await waitFor { find(words) != nil }
        try #require(find(words)).spokenPress()
    }

    /// ↩ as the window gets it, which gives the main button's answer once the question has stood there for a moment.
    func pressReturn() throws {
        let window = try #require(main.window)
        window.sendEvent(
            try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "\r",
                    charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)))
    }
}

extension OneAtATime {
    /// What is typed under "What needs doing?" becomes a goal the daemon tells the page of, and the stage says that it
    /// is being planned. Nothing waits for the user yet.
    @Test func aGoalTypedOnThePageIsBeingPlanned() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let page = try await GoalPage(rig), tab = page.tab, words = "The best tide chart is a dial"
        try await waitFor {
            page.main.window?.contentView?.layoutSubtreeIfNeeded()
            return tab.field.window != nil
        }
        tab.field.focus()
        let editor = try #require(page.main.window?.firstResponder as? NSTextView)
        editor.insertText(words, replacementRange: editor.selectedRange())
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))

        // The app reads no list here, so only the daemon's event can bring the goal.
        #expect(try await waitFor(10) { rig.app.trees.map(\.words) == [words] })
        let goal = try #require(rig.app.trees.first)
        #expect(goal.repoId == rig.project.id)
        #expect(try await waitFor { tab.place.page == .goal(goal.id) && tab.field.text.isEmpty })
        #expect(try await waitFor { page.find("is planning it") != nil })
        #expect(page.needs.isEmpty)
    }

    /// One OK does all of it: the task clicked out goes, the answer picked is given, and the rest may start. The goal
    /// is then on the stage at work, and waits for the user no more.
    @Test func startGivesTheOKForWhatIsLeftIn() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let page = try await GoalPage(rig), goal = try await page.planned(), place = page.tab.place
        try await page.press("Sound")
        try await page.press("Black")
        let begun = OverviewPlace.Draft(out: ["sound"], picked: [1: "Black"])
        #expect(try await waitFor { place.drafts[goal.id] == begun })

        #expect(
            try await waitFor {
                try page.pressReturn()
                return try rig.daemon.store.tree(goal.id)?.state == .running
            })
        let tree = try #require(try rig.daemon.store.tree(goal.id))
        #expect(tree["sound"]?.state == .dropped)
        #expect(tree.tasks.filter { $0.allowed && $0.state != .dropped }.map(\.id) == ["dial", "night"])
        #expect(tree.questions.map(\.answer) == ["Black"])
        #expect(try await waitFor { page.needs.isEmpty && place.page == .goal(goal.id) })
    }

    /// Plan Again puts Stop under the pointer, so a click right after it was for Plan Again. Later Stop stops the goal,
    /// and the stage goes on to what waits.
    @Test func stopIsNotPressedByTheClickBefore() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let page = try await GoalPage(rig), goal = try await page.planned(), place = page.tab.place
        var pressed = Date()
        #expect(
            try await waitFor {
                pressed = Date()
                try await page.press("Plan Again")
                return place.page == .goal(goal.id)
            })
        try await page.press("Stop")
        let early = Date() < pressed + StripCard.arming   // not on a Mac too busy to draw it in time
        _ = try await rig.app.get(SessionList())   // whatever the page sent before this has arrived
        #expect(try !early || rig.daemon.store.tree(goal.id)?.state == .draft)
        #expect(
            try await waitFor {
                if page.find("Stop") != nil { try await page.press("Stop") }
                return try rig.daemon.store.tree(goal.id)?.state == .stopped
            })
        #expect(try await waitFor { place.page == .desk && page.needs.isEmpty })
    }

    /// Whoever went elsewhere while their goal was on its way stays there.
    @Test func aGoalThatArrivesLateMovesNobody() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let page = try await GoalPage(rig), tab = page.tab
        tab.start("The best tide chart is a dial")
        tab.place.show(.today)
        #expect(try await waitFor(10) { rig.app.trees.count == 1 && !tab.field.sending })
        #expect(tab.place.page == .today)
    }

    /// The manager rewrites a task after the user read the plan, and the page hasn't heard of it when they press Start.
    /// The daemon refuses that OK: nothing may start, and the goal is on the stage again, still under Needs You.
    @Test func anOKForAnOlderPlanIsRefused() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let page = try await GoalPage(rig), goal = try await page.planned(), place = page.tab.place
        rig.app.stopHearing(rig.client)
        let changed = try await rig.client.call(TreePut(id: goal.id, task: "dial", title: "Dial with hands"))
        #expect(changed.revision > goal.revision && rig.app.trees.first?.revision == goal.revision)

        nonisolated(unsafe) var sent = false   // set on main: the page goes to the goal as the OK goes out
        withObservationTracking {
            _ = place.page
        } onChange: {
            sent = true
        }
        try await waitFor {
            try page.pressReturn()
            return sent
        }
        #expect(try await waitFor { place.page == .desk && page.find("Start") != nil })
        #expect(page.needs == [goal.id])
        let tree = try #require(try rig.daemon.store.tree(goal.id))
        #expect(tree.state == .draft && tree.revision == changed.revision)
        #expect(tree.tasks.allSatisfy { !$0.allowed && $0.state == .planned })
    }
}
