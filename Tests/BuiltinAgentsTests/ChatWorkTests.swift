import AppKit
import Core
import DesignKit
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// What the agent did, beside a chat's words or on a line under the message, and the field's one line.

private typealias Turn = SessionConversation.Turn
private typealias Step = SessionConversation.Step
private func at(_ second: Double) -> Date { Date(timeIntervalSince1970: second) }
private func ask(_ id: String, amid: Bool? = nil) -> Turn {
    var turn = Turn(id: id, role: .user, text: id, at: at(0))
    turn.amid = amid
    return turn
}
private func did(_ id: String, _ steps: [Step] = [Step(tool: "Bash", detail: "ls")], files: Int = 0) -> Turn {
    .init(
        id: id, role: .did, text: id, at: at(1), steps: steps,
        files: (0..<files).map { .init(path: "/p/src/\($0).ts", added: 2, removed: 1) })
}
private func say(_ id: String, over: Bool? = nil) -> Turn {
    var turn = Turn(id: id, role: .agent, text: id, at: at(2))
    turn.over = over
    turn.ended = at(22)
    return turn
}

private func allowed(_ id: String) -> Turn {
    var turn = Turn(id: id, role: .did, text: id, at: at(1))
    turn.note = ChatNotice(.allowed, "Allow make?")
    return turn
}

/// The words keep the middle of the pane while the work fits at their right, then move left for it, and in a narrower
/// pane stand in the middle again with the work over them.
@Test(
    arguments: [
        (1600, 440, 720, true), (1290, 285, 720, true), (1289, 284, 720, true), (1010, 14, 720, true),
        (1009, 144.5, 720, false), (748, 14, 720, false), (520, 14, 492, false)
    ] as [(CGFloat, CGFloat, CGFloat, Bool)])
@MainActor func theWordsMakeRoomForTheWork(pane: CGFloat, lead: CGFloat, column: CGFloat, wide: Bool) {
    let place = ChatPlacing(pane)
    #expect(place.lead == lead && place.column == column && place.isWide == wide)
    if wide { #expect(pane - lead - column - Metrics.chatWorkGap - Metrics.chatWork >= 32) }   // the marks' room
}

/// A message goes with its work and its answer. An answer the agent gave once woken goes with its own.
@Test(
    arguments: [
        ([ask("q"), did("d"), say("a"), ask("r"), say("b")], ["q, work a, a", "r, b"]),
        ([ask("q"), did("d"), ask("m", amid: true), did("e"), say("a")], ["q, work m", "m, work a, a"]),
        ([ask("q"), did("d"), say("a", over: true), did("e"), say("b")], ["q, work a, a", "work b, b"]),
        ([did("d"), say("a"), ask("q")], ["d, a", "q"]), ([], [])
    ] as [([SessionConversation.Turn], [String])])
func aMessageGoesWithItsWork(turns: [SessionConversation.Turn], parts: [String]) {
    let all = ChatPart.all(ChatItem.all(turns, ChatAnswer.all(turns, working: false)))
    #expect(all.map { $0.items.map(\.id).joined(separator: ", ") } == parts)
    #expect(all.map(\.start) == all.indices.map { all.prefix($0).reduce(0) { $0 + $1.items.count } })
}

/// The line of work that goes on tells of all of it, so it stays where the start of the work isn't drawn. That of work
/// that is over goes with its answer.
@Test(
    arguments: [
        ([ask("q"), ask("r"), did("d"), say("v"), say("w"), say("x")], false, 4, "r", ["work d, w, x"]),
        ([ask("q"), ask("r"), did("d"), say("v"), say("w"), say("x")], false, 1, "r", ["r, work d, v, w, x"]),
        ([ask("q"), did("d"), say("a", over: true), say("b", over: true), ask("r")], true, 3, "q", ["b", "r"])
    ] as [([SessionConversation.Turn], Bool, Int, String, [String])])
func thePartsOfWhatIsDrawn(
    turns: [SessionConversation.Turn], over: Bool, start: Int, first: String, parts: [String]
) {
    let items = ChatItem.all(turns, over ? ChatAnswer.all(turns, working: true) : [:])
    let all = ChatPart.all(items, from: start)
    #expect(all.map { $0.items.map(\.id).joined(separator: ", ") } == parts && all[0].id == first)
}

/// While the agent works its tools are out of sight, and between its words once their line is opened. Agents it started
/// and pictures it looked at stay in sight.
@Test func whatGoesOnShowsWordsAndHidesTools() {
    let looked = did("p", [Step(tool: "Read", detail: "a.png", id: "x", pictures: 1)])
    let turns = [ask("q"), did("d"), say("w"), looked, did("e")]
    func shown(_ open: Set<String>) -> [String] { ChatItem.all(turns, [:], open: open).map(\.id) }
    #expect(shown([]) == ["q", "work d", "w", "p"])
    #expect(shown(["work d"]) == ["q", "work d", "d", "w", "p", "e"])
    guard case .fold(let fold) = ChatItem.all(turns, [:])[1] else {
        Issue.record("nothing folded")
        return
    }
    #expect(fold.title == "1 files read, 2 commands" && fold.hides("d") && !fold.hides("w") && !fold.hides("p"))
}

/// A command that the card asks for isn't run yet, so it doesn't count, and there is no line while nothing else was
/// done. One that runs counts, and so does an agent that was started.
@Test func aCommandCountsOnceItRuns() {
    func line(_ steps: [Step], asks: Bool) -> String? {
        ChatItem.all([ask("q"), did("d", steps)], [:], asks: asks).lazy.compactMap {
            if case .fold(let fold) = $0 { fold.title } else { nil }
        }.first
    }
    let read = Step(tool: "Read", detail: "a.ts"), runs = Step(tool: "Bash", detail: "make", waits: true)
    var started = Step(tool: "Task", detail: "Look", waits: true)
    started.helpers = [.init(id: "h", task: "Look", started: at(1))]
    #expect(line([read, runs], asks: true) == "1 files read" && line([runs], asks: true) == nil)
    #expect(line([read, runs], asks: false) == "1 files read, 1 commands" && line([runs], asks: false) == "1 commands")
    #expect(line([started], asks: true) == "1 steps")
}

/// The line of work that goes on comes under what the agent said before it began, so those words stay where they are,
/// and under what the user allowed for it. It is the same line then. Beside the words it moves nothing, and once the
/// answer is there it stands over it.
@Test(
    arguments: [
        ([ask("q"), say("w"), did("d")], false, "q, w, work w"),
        ([ask("q"), say("w"), did("d"), say("v")], false, "q, w, work w, v"),
        ([ask("q"), did("d"), say("w")], false, "q, work d, w"),
        ([ask("q"), allowed("n"), did("d")], false, "q, n, work d"),
        ([ask("q"), say("w"), allowed("n"), did("d"), say("v")], false, "q, w, n, work w, v"),
        ([ask("q"), say("w"), did("d"), say("a")], true, "q, work a, a")
    ] as [([SessionConversation.Turn], Bool, String)])
func theLineOfWorkMovesNoWords(turns: [SessionConversation.Turn], over: Bool, order: String) {
    let answers = over ? ChatAnswer.all(turns, working: false) : [:]
    let part = ChatPart.all(ChatItem.all(turns, answers))[0]
    #expect(part.order(inLine: true).map { part.items[$0].id }.joined(separator: ", ") == order)
    #expect(part.order(inLine: false) == Array(part.items.indices))
}

@Test(arguments: [
    ("Read", "src/a.ts", "src/a.ts"), ("Bash", "npm test", "npm test"), ("Grep", "today", "Grep today"),
    ("mcp__docs__find", "", "docs: find"), ("Edit", "", "Edit")
])
func aStepInAListSaysWhatItWasGiven(tool: String, detail: String, words: String) {
    #expect(ChatSteps.row(tool, detail) == words)
}

/// The words stand beside the settings while they fit there, and take the whole width when they need more, or when the
/// field's own had no room beside the settings at rest.
@Test(
    arguments: [
        (90, 100, 288, 288, 100), (90, 101, 288, 288, nil), (101, 10, 288, 288, nil), (90, nil, 100, 288, nil),
        (90, 160, 228, 288, 160), (101, 10, 228, 288, nil), (90, 10, 340, 288, 48)
    ] as [(CGFloat, CGFloat?, CGFloat, CGFloat, CGFloat?)])
@MainActor func theFieldIsOneLineUntilMoreIsWritten(
    says: CGFloat, typed: CGFloat?, settings: CGFloat, atRest: CGFloat, left: CGFloat?
) {
    #expect(ChatFieldLine(says: says, typed: typed).beside(400, settings, atRest: atRest) == left)
}

extension OneAtATime {
    @MainActor private func chat(_ status: AgentStatus, asks: String = "") -> ChatModel {
        let app = BareApp().app
        var session = Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude", status: status)
        session.summary = asks
        app.sessions = [session]
        return ChatModel(id: "a", app: app)
    }
    @MainActor private func height(_ view: some View, _ width: CGFloat) -> CGFloat {
        NSHostingView(rootView: view.frame(width: width)).fittingSize.height
    }
    @MainActor private func foot(_ model: ChatModel, _ width: CGFloat) -> CGFloat {
        height(ChatFoot(model: model, field: ChatField.Handle()), width) - Metrics.chatInset
    }

    /// The field is 40 high in a wide pane and in one of four, and grows for a second line. In a narrow pane the
    /// settings have a line of their own.
    @Test func theFieldTakesOneLine() {
        let model = chat(.idle)
        model.show(
            .init(
                turns: [], more: false, known: true,
                setup: ChatSetup(
                    model: "claude-opus-5-6", effort: "high", mode: .auto, context: .init(used: 1, window: 10))))
        #expect(foot(model, 720) == 40 && foot(model, 492) == 40)
        #expect(foot(model, 400) > 60)
        model.draft.text = String(repeating: "word ", count: 30)
        #expect(foot(model, 492) > 60)
    }

    /// Whichever form the field has in a pane, the first letter leaves it that one, and it only grows with what is
    /// typed. So at work too, where the words that say when it is sent take the settings' place, be they longer or not.
    @Test(arguments: [AgentStatus.idle, .working], ["claude-opus-5-6", "gpt-6-luna"])
    func typingKeepsTheFieldsForm(status: AgentStatus, name: String) {
        let model = chat(status), isLong = name.hasPrefix("claude")
        let setup = ChatSetup(
            model: name, effort: isLong ? "high" : nil, mode: isLong ? .auto : nil, context: .init(used: 1, window: 10))
        model.show(.init(turns: [], more: false, known: true, setup: setup))
        for width in stride(from: 270, through: 530, by: 20) as StrideThrough<CGFloat> {
            let heights = ["", "a", "a few of them", "a few of them, and then some more words"].map { text in
                model.draft.text = text
                return foot(model, width)
            }
            #expect(heights[1] == heights[0] && heights == heights.sorted(), "\(width) wide: \(heights)")
        }
    }

    /// Deny and Allow stand on a short command's line. Under one that is longer, or has lines of its own, they have a
    /// line for themselves; a routine keeps them too.
    @Test func theAnswersStandOnTheCommandsLine() {
        func card(_ asks: String, _ width: CGFloat = 480) -> CGFloat {
            let model = chat(.waiting, asks: asks)
            return height(AskCard(model: model, session: model.session!, kind: .permission), width)
        }
        let short = card("Allow npm run build?")
        #expect(short < 60 && card("Allow npm run build?", 200) > short + 10)
        #expect(card("Allow npm run build --workspace apps/site --mode production --verbose now?") > short + 10)
        #expect(card("Allow make\nmake test?") > short + 20)
        // A command too long for the question is shown whole, and answered under it.
        let model = chat(.waiting, asks: "Allow swift test --filter a…?")
        model.height = 600
        let without = height(AskCard(model: model, session: model.session!, kind: .permission), 480)
        model.app.sessions[0].asksWhole = "swift test --filter a"
        let whole = height(AskCard(model: model, session: model.session!, kind: .permission), 480)
        #expect(whole > without + 10)
    }

    /// Beside the words the work adds no height to a chat; without room there, it takes a line. Five files show before
    /// the rest are asked for.
    @Test func theWorkStandsBesideTheWords() {
        let model = chat(.idle), app = model.app
        func part(_ files: Int) -> ChatPart {
            let turns = [ask("q"), did("d", files: files), say("a")]
            return ChatPart.all(ChatItem.all(turns, ChatAnswer.all(turns, working: false)))[0]
        }
        func tall(_ pane: CGFloat, _ files: Int) -> CGFloat {
            let place = ChatPlacing(pane)
            return height(
                ChatPartView(part: part(files), model: model, code: app.themes.codeInk, place: place) { turn in
                    Text(verbatim: turn.text).frame(height: 40)
                }, place.column + (place.isWide ? Metrics.chatWorkGap + Metrics.chatWork : 0))
        }
        let words = 2 * 40 + Metrics.chatGap
        #expect(tall(1300, 0) == words && tall(1300, 2) == words)
        #expect(tall(900, 2) > words + 20)
        let row = tall(1300, 5) - tall(1300, 4)
        #expect(row > 15 && abs(tall(1300, 9) - tall(1300, 5) - row) < 2)   // "4 more files" is one more row
        model.opened("q").all = true
        #expect(abs(tall(1300, 9) - tall(1300, 5) - 4 * row) < 2)
    }

    /// What was done for a message and the answer to it fade while the message is changed, as they leave the chat with it.
    @Test(arguments: [1300, 900] as [CGFloat]) func whatLeavesTheChatFades(pane: CGFloat) throws {
        let model = chat(.idle), place = ChatPlacing(pane), turns = [ask("q"), did("d", files: 1), say("a")]
        let part = ChatPart.all(ChatItem.all(turns, ChatAnswer.all(turns, working: false)))[0]
        /// How dark the message, the answer, and the work between or beside them are.
        func inks(leaves: Bool) throws -> [Double] {
            let host = NSHostingView(
                rootView: ChatPartView(
                    part: part, model: model, code: .labelColor, place: place, leaves: leaves
                ) { _ in Color.black.frame(width: 40, height: 40) })
            host.frame.size = host.fittingSize
            host.layoutSubtreeIfNeeded()
            let map = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: map)
            let dots = CGFloat(map.pixelsHigh) / host.bounds.height
            func darkest(_ box: CGRect) -> Double {
                stride(from: box.minX * dots, to: box.maxX * dots, by: 1).flatMap { x in
                    stride(from: box.minY * dots, to: box.maxY * dots, by: 1).map { y in
                        map.colorAt(x: Int(x), y: Int(y)).map { Double($0.alphaComponent) } ?? 0
                    }
                }.max() ?? 0
            }
            let size = host.bounds.size
            return [
                darkest(.init(x: 0, y: 0, width: 40, height: 40)),
                darkest(.init(x: 0, y: size.height - 40, width: 40, height: 40)),
                darkest(
                    place.isWide
                        ? .init(x: size.width - Metrics.chatWork, y: 0, width: Metrics.chatWork, height: size.height)
                        : .init(x: 0, y: 42, width: 200, height: size.height - 84))
            ]
        }
        let other = InkShade.other.rawValue
        for (ink, share) in zip(zip(try inks(leaves: true), try inks(leaves: false)), [1, other, other]) {
            #expect(ink.1 > 0.3 && abs(ink.0 / ink.1 - share) < 0.05)
        }
    }

    /// In a narrow pane what was done takes a second line before a word of it is cut.
    @Test func whatWasDoneIsWhole() {
        var failed = Step(tool: "Bash", detail: "make")
        failed.failed = true
        let turns = [ask("q"), did("d", [Step(tool: "Read", detail: "a.ts"), Step(tool: "Bash", detail: "ls"), failed])]
        let model = chat(.working), part = ChatPart.all(ChatItem.all(turns, [:]))[0]
        func tall(_ pane: CGFloat) -> CGFloat {
            let place = ChatPlacing(pane)
            return height(
                ChatPartView(part: part, model: model, code: .labelColor, place: place) { turn in
                    Text(verbatim: turn.text).frame(height: 40)
                }, place.column)
        }
        #expect(tall(220) > tall(500))
    }
    /// So does the line of a run of tools that stands by itself.
    @Test func whatARunOfToolsDidIsWhole() {
        var turn = did("d", [Step(tool: "Bash", detail: "make")])
        turn.text = "Searched for 1 pattern, read 1 file, edited 5 files, ran 1 command"
        let model = chat(.idle)
        func tall(_ width: CGFloat) -> CGFloat {
            height(TurnView(turn: turn, model: model, code: .labelColor), width)
        }
        #expect(tall(260) > tall(600))
    }

    /// A file's change shows under the message in a wide pane and under the file's row in a narrow one, and stays open
    /// between the two.
    @Test func aFilesChangeShowsInTheColumn() {
        let model = chat(.idle)
        let turns = [ask("q"), did("d", files: 1), say("a")]
        let part = ChatPart.all(ChatItem.all(turns, ChatAnswer.all(turns, working: false)))[0]
        func tall(_ pane: CGFloat) -> CGFloat {
            height(
                ChatPartView(part: part, model: model, code: .labelColor, place: ChatPlacing(pane)) { turn in
                    Text(verbatim: turn.text).frame(height: 40)
                }, 964)
        }
        let wide = tall(1300), narrow = tall(900), opened = model.opened("q")
        opened.changes["/p/src/0.ts"] = [
            Hunk(
                header: "", oldStart: 1, newStart: 1,
                lines: (0..<6).map { DiffLine(kind: .add, text: "\($0)") })
        ]
        #expect(tall(1300) > wide + 80 && tall(900) == narrow)   // its list is closed
        opened.lists = true
        #expect(tall(900) > narrow + 80)
    }
}
