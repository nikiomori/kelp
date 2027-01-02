import Agents
import AppKit
import Core
import Foundation
import Observation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import Daemon
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// A goal from the page's field to the user's OK: the page in its window, over a daemon of the test's own.

/// Agents Overview's page over `rig`'s daemon. Every agent there is `cat`, the manager and the tasks' ones alike, and a
/// turn of theirs ends when the test says so.
@MainActor private struct GoalPage {
    let rig: AppRig, main: MainWindowController, tab: OverviewTab
    /// What stands under Needs You.
    var needs: [String] { OverviewNeed.all(rig.app).map(\.id) }

    /// `manager` is the agent that manages the goals. Kelp draws the conversations of "claude", which is `cat` here
    /// too.
    init(_ rig: AppRig, manager: String = "fake") async throws {
        var fake = AgentManifest(id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "cat"])
        fake.quietSeconds = 3600
        try AgentManifest.saveOverride(fake, dir: Paths.agents(in: rig.root))
        if manager != fake.id {
            fake.id = manager
            try AgentManifest.saveOverride(fake, dir: Paths.agents(in: rig.root))
        }
        // The page watches the plans' limits, and to read them the daemon would start the Codex it finds on this Mac.
        for (key, value) in [
            (SettingKeys.readPlans.key, false), (SettingKeys.overviewTalk.key, "everywhere"),
            (SettingKeys.overviewAgent.key, .string(manager)), (SettingKeys.defaultAgent.key, "fake")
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

    /// A goal that the manager has split into three tasks, with a question, and whose plan is open.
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
                needs == [id] && rig.app.trees.first?.revision == goal.revision
            })
        tab.place.show(.goal(id))
        #expect(try await waitFor { find("Not Needed") != nil })
        tab.focus()
        return goal
    }

    /// The first text or button on the page that says `words`.
    func find(_ words: String) -> NSObject? {
        main.window?.contentView?.layoutSubtreeIfNeeded()
        return spoken(in: tab.view).first { element in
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

    /// Types `words` in the field that hints `hint`, and returns what edits it.
    func type(_ words: String, in hint: String) throws -> NSTextView {
        try #require(tab.view.allSubviews(of: StartPrompt.self).first { $0.placeholder == hint }).focus()
        let editor = try #require(main.window?.firstResponder as? NSTextView)
        editor.insertText(words, replacementRange: editor.selectedRange())
        return editor
    }

    /// ↩ as the window gets it, which gives the main button's answer once the question has stood there for a moment.
    func pressReturn(held: Bool = false) throws {
        let window = try #require(main.window)
        window.sendEvent(
            try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "\r",
                    charactersIgnoringModifiers: "\r", isARepeat: held, keyCode: 36)))
    }
}

extension OneAtATime {
    /// What is typed under "What needs doing?" goes to the manager and stands in its conversation. Tasks it makes of
    /// it come up under that, where one click keeps them for later, and another there starts them all.
    @Test func whatIsTypedComesBackAsTasks() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let page = try await GoalPage(rig, manager: Session.claudeAgent), tab = page.tab
        try await waitFor {
            page.main.window?.contentView?.layoutSubtreeIfNeeded()
            return tab.field.prompt.window != nil
        }
        tab.field.focus()
        let editor = try #require(page.main.window?.firstResponder as? NSTextView),
            words = "Share a station, and the typo"
        editor.insertText(words, replacementRange: editor.selectedRange())
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(tab.place.page == .manager && tab.field.isEmpty)
        #expect(try await waitFor(10) { rig.app.workbench.overviewChat != nil && page.find(words) != nil })
        #expect(rig.app.trees.isEmpty && page.needs.isEmpty)

        let client = rig.client, manager = try #require(try rig.daemon.store.overviewSession())
        let id = try await client.call(TreeBegin(repoId: rig.project.id, title: "Two things", words: words)).id
        for task in ["share", "typo"] {
            _ = try await client.call(
                TreePut(id: id, task: task, title: task.capitalized, words: "Do it.", done: "It is done."))
        }
        _ = try await client.call(SessionHook(id: manager.id, event: "done"))   // they are shown once they are whole
        #expect(try await waitFor(10) { page.needs == [id] && page.find("2 new tasks") != nil })
        #expect(tab.place.page == .manager)

        func press(_ words: String, _ state: TaskTree.State) async throws -> Bool {
            try await waitFor {   // a click just after they came up does nothing
                if page.find(words) != nil { try await page.press(words) }
                return try rig.daemon.store.tree(id)?.state == state
            }
        }
        #expect(try await press("Add to Tasks", .later))
        #expect(try await waitFor { page.needs.isEmpty && page.find("2 new tasks") == nil })
        tab.place.show(.goal(id))
        #expect(try await waitFor { page.find("Start Now") != nil && page.find("Add to Tasks") == nil })
        #expect(try await press("Start Now", .running))
        #expect(try rig.daemon.store.tree(id)?.tasks.allSatisfy(\.allowed) == true)
        #expect(try await waitFor { tab.place.page == .manager })   // it is no goal, so it has no page

        // ↩ starts what stands there, from the empty field: the page's own, and the one of the manager's whole chat.
        for (name, inChat) in [("One", false), ("Another", true)] {
            if inChat { rig.app.workbench.focus(session: manager.id) }
            let more = try await client.call(TreeBegin(repoId: rig.project.id, title: name, words: "A typo")).id
            _ = try await client.call(
                TreePut(id: more, task: "typo", title: "Typo", words: "Fix it.", done: "It reads."))
            #expect(try await waitFor(10) { page.needs.contains(more) && page.find("1 new task") != nil })
            tab.focus()
            #expect(try await waitFor { page.main.window?.firstResponder is NSTextView }, "\(name)")
            #expect(
                try await waitFor {
                    try page.pressReturn()
                    return try rig.daemon.store.tree(more)?.state == .running
                }, "\(name)")
        }
    }

    /// The same on the page: what the user writes under new tasks may correct them, so ↩ in the empty field starts them
    /// no more until the manager changed them and is through.
    /// Those kept for later start on their own page by the same rule.
    @Test(arguments: [false, true])
    func returnOnThePageDoesNotStartWhatWasJustCorrected(kept: Bool) async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let page = try await GoalPage(rig, manager: Session.claudeAgent), client = rig.client, tab = page.tab
        try await waitFor {
            page.main.window?.contentView?.layoutSubtreeIfNeeded()
            return tab.field.prompt.window != nil
        }
        tab.field.text = "Fix the typo"
        tab.field.submit()
        #expect(try await waitFor(10) { rig.app.workbench.overviewChat != nil })
        let manager = try #require(try rig.daemon.store.overviewSession())
        let id = try await client.call(TreeBegin(repoId: rig.project.id, title: "One", words: "A typo")).id
        func put(_ title: String) async throws {
            _ = try await client.call(TreePut(id: id, task: "typo", title: title, words: "Fix it.", done: "It reads."))
            _ = try await client.call(SessionHook(id: manager.id, event: "done"))
        }
        func state() throws -> TaskTree.State? { try rig.daemon.store.tree(id)?.state }
        try await put("Typo")
        #expect(try await waitFor(10) { page.find("1 new task") != nil })
        if kept {
            _ = await NewTasks.tell(.later, of: try #require(rig.app.trees.first), rig.app)
            tab.place.show(.goal(id))
            #expect(try await waitFor { page.find("Start Now") != nil && tab.field.page == .goal(id) })
        }
        tab.field.text = "No, the other one"
        tab.field.submit()
        tab.focus()
        #expect(try await waitFor { page.main.window?.firstResponder is NSTextView && tab.field.isEmpty })
        let until = Date() + StripCard.arming * 2
        try await waitFor {
            try page.pressReturn()
            return Date() > until
        }
        for _ in 0..<2 { _ = try await client.call(Ping()) }
        #expect(try state() == (kept ? .later : .draft))
        try await put("Typo on the other page")
        #expect(
            try await waitFor(10) {
                try page.pressReturn()
                return try state() == .running
            })
    }

    /// In the manager's whole chat too, with the keyboard in the empty field or on the page. Held down, or with them
    /// out of sight, ↩ never starts them.
    @Test(arguments: [true, false])
    func returnDoesNotStartWhatWasJustCorrected(inField: Bool) async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let page = try await GoalPage(rig, manager: Session.claudeAgent), client = rig.client
        try await waitFor {
            page.main.window?.contentView?.layoutSubtreeIfNeeded()
            return page.tab.field.prompt.window != nil
        }
        page.tab.field.focus()
        let first = try #require(page.main.window?.firstResponder as? NSTextView)
        first.insertText("Fix the typo", replacementRange: first.selectedRange())
        first.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(try await waitFor(10) { rig.app.workbench.overviewChat != nil })
        let manager = try #require(try rig.daemon.store.overviewSession())
        rig.app.workbench.focus(session: manager.id)
        #expect(try await waitFor(10) { page.tab.pane?.session.pane.chat != nil })
        let model = try #require(page.tab.pane?.session.pane.chat?.model)
        let id = try await client.call(TreeBegin(repoId: rig.project.id, title: "One", words: "A typo")).id
        func put(_ title: String) async throws {
            _ = try await client.call(TreePut(id: id, task: "typo", title: title, words: "Fix it.", done: "It reads."))
            _ = try await client.call(SessionHook(id: manager.id, event: "done"))
        }
        func isArmed() -> Bool {
            model.tasksCame.map { Date().timeIntervalSince($0) > StripCard.arming } == true
        }
        /// Several presses, none of which may start them.
        func startsNothing(held: Bool = false, _ line: Int = #line) async throws {
            let came = model.tasksCame
            for _ in 0..<3 { try page.pressReturn(held: held) }
            #expect(model.tasksCame == came, "line \(line)")   // a press that starts them empties it
            for _ in 0..<2 { _ = try await client.call(Ping()) }   // the first lets it ask, the second comes after that
            #expect(try rig.daemon.store.tree(id)?.state == .draft, "line \(line)")
        }
        try await put("Typo")
        #expect(try await waitFor(10) { page.find("1 new task") != nil && isArmed() })

        rig.app.workbench.focus(session: manager.id)
        #expect(try await waitFor { page.main.window?.firstResponder is NSTextView })
        try await startsNothing(held: true)
        model.endInSight = false
        try await startsNothing()
        model.endInSight = true

        let field = try #require(page.main.window?.firstResponder as? NSTextView)
        field.insertText("No, the other one", replacementRange: field.selectedRange())
        try page.pressReturn()
        #expect(field.string.isEmpty)
        if !inField { page.main.window?.makeFirstResponder(page.tab.view) }
        try await startsNothing()
        _ = try await client.call(SessionHook(id: manager.id, event: "working"))
        #expect(try await waitFor { model.session?.status == .working })
        model.tasksCame = .distantPast   // as when the chat is drawn anew
        try await startsNothing()
        _ = try await client.call(SessionHook(id: manager.id, event: "done"))
        model.tasksCame = nil
        #expect(try await waitFor { model.session?.status.isAtWork == false })
        try await startsNothing()

        try await put("Typo on the other page")
        #expect(try await waitFor(10) { isArmed() })
        try page.pressReturn()
        #expect(try await waitFor { try rig.daemon.store.tree(id)?.state == .running })
    }

    /// What the manager writes about a project comes up as it is written, and what the user says there is added to it as
    /// they said it. Edit opens the file itself.
    @Test func theManagersPageAboutAProjectIsReadAndAddedTo() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let page = try await GoalPage(rig), client = rig.client, id = rig.project.id
        page.tab.place.show(.project(id))
        #expect(try await waitFor(10) { page.find("Nothing yet.") != nil })
        let path = try await client.call(
            ProjectKnow(repoId: id, what: "The tide page.", places: ["Sources/Card: the station card"])
        ).path
        #expect(try await waitFor(10) { page.find("The tide page.") != nil && page.find("Nothing yet.") == nil })
        #expect(page.find("What it is") != nil && page.find("Sources/Card the station card") != nil)
        #expect(page.find("How work lands here") == nil)   // nothing is known about that

        let editor = try page.type(
            "Never change the colours", in: "Tell the manager something about \(rig.project.name)")
        #expect(
            try await waitFor {
                editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
                return ProjectNotes(try await client.call(ProjectPage(repoId: id)).text)[.told]
                    == ["- Never change the colours"]
            })
        #expect(try await waitFor { page.find("From you") != nil && page.find("Never change the colours") != nil })
        try await page.press("Edit")
        #expect(try await waitFor(10) { rig.app.workbench.focusedTab?.hasSuffix(path) == true })
    }

    /// A task that lands with a draft is looked at before it is built. What the user says about it goes to the manager,
    /// and ↩ on the next draft has that one built, as it is picked there.
    @Test func aDraftIsChangedAndThenBuilt() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let page = try await GoalPage(rig), client = rig.client, store = rig.daemon.store
        let id = try await client.call(TreeBegin(repoId: rig.project.id, title: "Share", words: "Share a station")).id
        let ready = try await client.call(
            TreePut(id: id, task: "share", title: "Share", words: "Draw it.", done: "It is shared.", lands: .draft))
        _ = try await client.call(TreeAllow(id: id, revision: ready.revision))
        func task() throws -> TreeTask { try #require(try store.tree(id)?["share"]) }
        #expect(try await waitFor(20) { try task().chat != nil })
        let chat = try #require(try task().chat), need = "\(id)/share"
        func show(_ words: String) async throws {
            let draft = TreeDraft(
                words: words, options: [.init(name: "At the top"), .init(name: "Under the card")],
                parts: [.init(name: "Also as a picture", isOn: true), .init(name: "Copy the times", isOn: false)])
            _ = try await client.call(TreeShow(session: chat, draft: draft))
            #expect(try await waitFor(10) { page.needs == [need] && page.find(words) != nil })
        }
        try await show("Where should it be?")
        #expect(page.tab.place.page == .manager)   // it waits beside the conversation
        try await page.press("Look at It")
        #expect(page.tab.place.page == .task(id, "share"))
        #expect(try await waitFor { page.find("Not Needed") != nil })

        let editor = try page.type("Beside the name", in: "What should be different?")
        #expect(
            try await waitFor {
                editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
                return try task().talk?.last?.words == "Beside the name"
            })
        #expect(try await waitFor(10) { try store.overviewSession() != nil })   // the words start its chat
        let manager = try #require(try store.overviewSession())
        #expect(
            try await waitFor(10) {
                try await client.call(SessionRead(id: manager.id)).contains("This is about draft 1 of “share”")
            })
        #expect(try await waitFor { page.needs.isEmpty })
        #expect(page.tab.place.page == .task(id, "share"))   // whoever wrote there goes on there

        _ = try await client.call(TreeRevise(id: id, task: "share", words: "Put it beside the name."))
        #expect(try task().state == .working)
        try await show("It is beside the name now")
        #expect(page.find("Beside the name") != nil && page.find("Put it beside the name.") != nil)
        try await page.press("Under the card")
        try await page.press("Copy the times")
        page.tab.focus()
        #expect(
            try await waitFor {
                try page.pressReturn()
                return try task().approved != nil
            })
        let ok = try #require(try task().approved)
        #expect(ok.draft == 2 && ok.option == "Under the card" && ok.parts.allSatisfy(\.isOn))
        #expect(try await waitFor { page.needs.isEmpty })
        #expect(
            try await waitFor(10) {
                _ = try await client.call(SessionHook(id: chat, event: "done"))   // it reads on once its turn is over
                return try await client.call(SessionRead(id: chat)).contains("The user said OK to draft 2")
            })
    }

    /// One OK does all of it: the task clicked out goes, the answer picked is given, and the rest may start. The goal
    /// is then shown at work, and waits for the user no more.
    @Test func startGivesTheOKForWhatIsLeftIn() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let page = try await GoalPage(rig), goal = try await page.planned(), place = page.tab.place
        try await page.press("Sound")
        try await page.press("Black")
        let begun = OverviewPlace.Draft(out: ["sound"], picked: [1: "Black"])
        #expect(try await waitFor { place.drafts[goal.id] == begun })
        page.tab.focus()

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

    /// Not Needed right after the plan came up was for what stood there before. Later it stops the goal, and the page
    /// goes on to what waits.
    @Test func aPlanThatIsNotNeededGoes() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let page = try await GoalPage(rig), goal = try await page.planned(), place = page.tab.place
        place.answers.moved = Date()
        try await page.press("Not Needed")
        let early = place.answers.moved + StripCard.arming > Date()   // not on a Mac too busy to press it in time
        _ = try await rig.app.get(SessionList())   // whatever the page sent before this has arrived
        #expect(try !early || rig.daemon.store.tree(goal.id)?.state == .draft)
        #expect(
            try await waitFor {
                if page.find("Not Needed") != nil { try await page.press("Not Needed") }
                return try rig.daemon.store.tree(goal.id)?.state == .stopped
            })
        #expect(try await waitFor { place.page == .manager && page.needs.isEmpty })
    }

    /// What is typed under a plan goes to the manager as words about that goal, and the plan waits for its next one.
    @Test func wordsUnderAPlanAreAboutThatGoal() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let page = try await GoalPage(rig), goal = try await page.planned()
        let editor = try page.type("In knots", in: "What should be different?")
        #expect(
            try await waitFor {
                editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
                return page.needs.isEmpty
            })
        #expect(page.tab.place.page == .goal(goal.id) && page.tab.field.isEmpty)
        #expect(try await waitFor { page.find("In knots") != nil })   // at once, before its chat has it
        let manager = try #require(try rig.daemon.store.overviewSession())
        #expect(
            try await waitFor(10) {
                try await rig.client.call(SessionRead(id: manager.id)).contains("This is about the task tree")
            })
        #expect(try rig.daemon.store.tree(goal.id)?.state == .draft)
    }

    /// What the manager suggests stands under its words. Start makes a goal of it, whose tasks are still the user's to
    /// look at, and what they leave goes.
    @Test func aSuggestionIsStartedOrLeft() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let page = try await GoalPage(rig), repo = rig.project.id, news = rig.daemon.follows.news
        func suggest(_ title: String) throws {
            try news.change {
                $0.ideas.append(.init(repoId: repo, title: title, why: "It helps.", words: "Draw a dial"))
            }
        }
        let manager = try await rig.client.call(OverviewSend(text: "What is next?"))
        _ = try await rig.client.call(SessionHook(id: manager.id, event: "done"))
        try suggest("A dial")
        #expect(try await waitFor(10) { rig.app.ideas.count == 1 && page.find("Not Now") != nil })
        try await page.press("Not Now")
        #expect(try await waitFor(5) { rig.app.ideas.isEmpty && news.kept.left.map(\.title) == ["A dial"] })
        try suggest("The wind")
        #expect(try await waitFor(5) { page.find("Start") != nil })
        try await page.press("Start")
        #expect(
            try await waitFor(10) { rig.app.trees.first?.words == "The wind\nDraw a dial" && rig.app.ideas.isEmpty })
        #expect(rig.app.trees.first?.state == .draft)
    }

    /// The first words start the manager, which the talking was off for. Whoever went elsewhere while they were on
    /// their way stays there.
    @Test func wordsThatArriveLateMoveNobody() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let page = try await GoalPage(rig), tab = page.tab
        let dial = try madePicture("dial", bar: 40)
        _ = try await rig.client.call(SettingsSet(key: SettingKeys.overviewTalk.key, value: "off"))
        #expect(
            try await waitFor(3) {
                page.find("What should we do?") != nil && rig.app.settings[SettingKeys.overviewTalk] == "off"
            })
        tab.field.said = Said(words: "The best tide chart is a dial", files: [dial])
        tab.field.submit()
        tab.place.show(.today)
        #expect(try await waitFor(10) { rig.app.workbench.overviewChat != nil && !tab.place.sending })
        #expect(rig.app.settings[SettingKeys.overviewTalk] == "everywhere")
        let manager = try #require(rig.app.workbench.overviewChat).id
        #expect(   // the picture goes along
            try await waitFor(10) {
                try await rig.client.call(SessionRead(id: manager)).contains((dial as NSString).lastPathComponent)
            })
        #expect(tab.place.page == .today)
    }

    /// The manager rewrites a task after the user read the plan, and the page hasn't heard of it when they press Start.
    /// The daemon refuses that OK: nothing may start, and the goal is asked about again.
    @Test func anOKForAnOlderPlanIsRefused() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let page = try await GoalPage(rig), goal = try await page.planned(), place = page.tab.place
        rig.app.stopHearing(rig.client)
        let changed = try await rig.client.call(TreePut(id: goal.id, task: "dial", title: "Dial with hands"))
        #expect(changed.revision > goal.revision && rig.app.trees.first?.revision == goal.revision)

        let need = try #require(OverviewNeed.all(rig.app).first)
        try await waitFor {
            try page.pressReturn()
            return place.answers.sent(need)
        }
        #expect(try await waitFor { !place.answers.sent(need) && page.find("Start") != nil })
        #expect(page.needs == [goal.id])
        let tree = try #require(try rig.daemon.store.tree(goal.id))
        #expect(tree.state == .draft && tree.revision == changed.revision)
        #expect(tree.tasks.allSatisfy { !$0.allowed && $0.state == .planned })
    }
}
