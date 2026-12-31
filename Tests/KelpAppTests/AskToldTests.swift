import AppKit
import Core
import Foundation
import SwiftUI
import TestSupport
import Testing
import os

@testable import BuiltinAgents
@testable import KelpKit

// What an agent asks, in the language its chat is read in.

private let russian = Locale.Language(identifier: "ru")

/// Stands in for macOS: it says a line in capitals and leaves code as it is. A name stays only in the sentence that
/// tells what there is to choose from: alone it would be the word it is.
private func capitals(_ line: AttributedString) -> AttributedString {
    let names = String(line.characters).hasPrefix("I choose ") ? ["Redis"] : []
    return line.runs.reduce(into: AttributedString()) { whole, run in
        let words = String(line[run.range].characters)
        let code = run.inlinePresentationIntent?.contains(.code) == true
        let told = names.reduce(words.uppercased()) { $0.replacing($1.uppercased(), with: $1) }
        whole += AttributedString(code ? words : told, attributes: run.attributes)
    }
}

/// A word alone comes back as a dictionary has it, and a name as the word it is, so an answer in English is translated
/// in a sentence, which goes again. What the agent wrote as code stays.
@Test func aQuestionComesInTheReadersLanguage() async throws {
    let heard = OSAllocatedUnfairLock(initialState: [String]())
    let mac: ChatTranslation.Translator = { lines, _ in
        heard.withLock { $0 += lines.map { String($0.characters) } }
        return lines.map(capitals)
    }
    let queue = AskWords(
        says: ["Which of these should keep the queue?", "It is fast, see `Queue.swift`"],
        answers: ["Redis (Recommended)", "In memory", "neither of the two", "Always allow: touch *"],
        command: "touch a.txt")
    #expect(
        try await ChatTranslation.asked(queue, to: russian, by: mac) == [
            "Which of these should keep the queue?": "WHICH OF THESE SHOULD KEEP THE QUEUE?",
            "It is fast, see `Queue.swift`": "IT IS FAST, SEE `Queue.swift`", "Redis": "Redis",
            "In memory": "IN MEMORY", "neither of the two": "NEITHER OF THE TWO",
            "Always allow: touch *": "ALWAYS ALLOW: touch *"
        ])
    #expect(heard.withLock { $0 }.contains("I choose between Redis and In memory."))

    heard.withLock { $0 = [] }
    let german = AskWords(says: ["Soll die Warteschlange im Speicher bleiben oder nicht?"], answers: ["Ja", "Nein"])
    #expect(try await ChatTranslation.asked(german, to: russian, by: mac)["Ja"] == "JA")
    #expect(heard.withLock { $0.contains("Ja") && !$0.contains { $0.hasPrefix("Answer") } }, "it isn't English")
    let already = AskWords(says: ["Где хранить очередь загрузок?"], answers: ["Redis", "В памяти"])
    #expect(
        try await ChatTranslation.asked(already, to: russian, by: { _, _ in throw CocoaError(.fileReadUnknown) }) == [:]
    )
}

/// What stays as it is in an answer: code, a path, an option, and the command it is about, or how that begins.
@Test(
    arguments: [
        ("Yes, and don't ask again for: touch *", "touch a.txt", ["touch *"]),
        ("Yes, and don't ask again for npm run commands", "npm run build", ["npm run"]),
        ("Always allow make", "make build", ["make"]), ("Yes, make it so", "make build", []),
        ("Keep `retry` in Sources/Queue.swift", nil, ["`retry`", "Sources/Queue.swift"]),
        ("Push with --force", nil, ["--force"]), ("Yes, go on", "git push", [])
    ] as [(String, String?, [String])])
func whatIsCodeInAnAnswerStays(answer: String, command: String?, code: [String]) {
    let line = ChatTranslation.coded(answer, command)
    let found = line.runs.filter { $0.inlinePresentationIntent == .code }.map { String(line[$0.range].characters) }
    #expect(found == code && String(line.characters) == answer)
}

private func asks(_ id: String, _ change: (inout Session) -> Void = { _ in }) -> Session {
    var session = Session(id: id, cwd: "/p", command: "claude", agent: "claude", status: .waiting)
    session.summary = "Which layout should the page have?"
    (session.choices, session.choiceNotes) = (["Grid (Recommended)", "A list"], ["All of it in columns", ""])
    change(&session)
    return session
}

/// What VoiceOver reads of `view`.
@MainActor private func words(_ view: some View) -> String {
    let host = NSHostingView(rootView: view.frame(width: 520))
    host.frame.size = host.fittingSize
    let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: true)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    return spoken(in: host).compactMap(\.spokenWords).joined(separator: "\n")
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct AskedInTheReadersLanguage {
        /// An app whose Mac translates, and how many times it did.
        private func rig(_ sessions: [Session]) -> (app: AppModel, told: AskTold, times: () -> Int) {
            let app = BareApp().app, told = AskTold.of(app), times = OSAllocatedUnfairLock(initialState: 0)
            told.reads = russian
            told.translator = { lines, _ in
                times.withLock { $0 += 1 }
                return lines.map(capitals)
            }
            app.sessions = sessions
            return (app, told, { times.withLock { $0 } })
        }

        /// It is made once, as the question comes, and only for a chat that is read in another language. A switch that
        /// is turned while the question stands counts at once.
        @Test func aQuestionIsTranslatedAsItComes() async throws {
            let font = asks("b") { $0.summary = "Which font should the page have?" }
            let (app, told, times) = rig([asks("a") { $0.status = .working }, font])
            told.start()
            ChatModel.translate("a", true, in: app)
            app.sessions[0].status = .waiting
            #expect(try await waitFor { told.line(app.sessions[0]) == "WHICH LAYOUT SHOULD THE PAGE HAVE?" })
            #expect(times() == 1 && told.line(app.sessions[1]) == nil, "\(times())")
            ChatModel.translate("b", true, in: app)
            #expect(try await waitFor { told.line(app.sessions[1]) == "WHICH FONT SHOULD THE PAGE HAVE?" })
            ChatModel.translate("b", false, in: app)
            #expect(told.line(app.sessions[1]) == nil && told.line(app.sessions[0]) != nil && times() == 2)
        }

        /// The chat's card says the question, the answers and what they mean, all at once when all of it is there.
        @Test func theChatsCardIsInTheReadersLanguage() async throws {
            let (app, told, _) = rig([asks("a")])
            ChatModel.translate("a", true, in: app)
            let model = ChatModel(id: "a", app: app)
            func card() -> String {
                words(AskCard(model: model, session: app.sessions[0], kind: .choices(app.sessions[0].choices ?? [])))
            }
            let before = card()
            #expect(before.contains("Which layout should the page have?") && before.contains("All of it in columns"))
            for asks in app.sessions[0].askWords { try await told.made(asks) }
            let after = card()
            for said in ["WHICH LAYOUT SHOULD THE PAGE HAVE?", "GRID", "A LIST", "ALL OF IT IN COLUMNS"] {
                #expect(after.contains(said), "\(after)")
            }
            #expect(!after.contains("Which layout") && !after.contains("in columns"))
            // The answers moved as their words changed: a click on its way then answers nothing.
            await model.arm(model.card?.question)
            #expect(model.isArmed)
            ChatModel.translate("a", false, in: app)
            #expect(!model.isArmed)
            await model.armAnew()
            #expect(model.isArmed)
            ChatModel.translate("a", true, in: app)

            let question = SessionQuestion(
                question: "Which font?", options: [.init(label: "A thin one", about: "Is light")])
            app.sessions = [asks("a") { ($0.choices, $0.choiceNotes, $0.questions) = (nil, nil, [question]) }]
            for asks in app.sessions[0].askWords { try await told.made(asks) }
            let sheet = words(
                QuestionsCard(model: model, sheet: ChatSheet([question]), said: told.said(by: app.sessions[0])))
            #expect(["WHICH FONT?", "A THIN ONE", "IS LIGHT"].allSatisfy(sheet.contains), "\(sheet)")
        }

        /// Agents Overview's answers move as their words change, too.
        @Test func anAnswerOnTheStageWaitsForItsNewWords() async throws {
            let (app, told, _) = rig([asks("a")])
            ChatModel.translate("a", true, in: app)
            let model = OverviewModel(app: app), answers = OverviewAnswers()
            let stage = Stage(
                app: app, model: model, place: OverviewPlace(), answers: answers,
                desk: OverviewDesk(model.cards, app: app, since: model.today), costs: nil, wide: false)
            let page = NSHostingView(
                rootView: ChatAsks(stage: stage, need: .chat(app.sessions[0]), session: app.sessions[0]))
            let window = NSWindow(
                contentRect: .init(x: 0, y: 0, width: 500, height: 500), styleMask: [.borderless], backing: .buffered,
                defer: true)
            window.contentView = page
            page.layoutSubtreeIfNeeded()
            answers.moved = .distantPast
            for asks in app.sessions[0].askWords { try await told.made(asks) }
            #expect(
                try await waitFor {
                    page.layoutSubtreeIfNeeded()
                    return !answers.stands()
                })
        }

        /// So does the line that stays in the chat once it is answered.
        @Test func anAnsweredQuestionStaysInTheReadersLanguage() async throws {
            let (app, _, _) = rig([asks("a") { $0.status = .working }])
            ChatModel.translate("a", true, in: app)
            let model = ChatModel(id: "a", app: app)
            var note = ChatNotice(.answered, "Which layout should the page have?", more: "Grid: In columns\nA list")
            note.answer = "A list"
            #expect(model.translates && words(ChatNoteLine(note: note, model: model)).contains("Which layout"))
            #expect(
                try await waitFor {
                    words(ChatNoteLine(note: note, model: model)).contains("WHICH LAYOUT SHOULD THE PAGE HAVE? A LIST")
                })
        }

        /// The strip's card changes its words while it is up. The agent gets its own answer, as it wrote it.
        @Test func theStripsCardAnswersInTheAgentsWords() async throws {
            _ = NSApplication.shared
            let (app, told, _) = rig([asks("a")]), translator = told.translator
            told.translator = nil   // its words come once the answers take clicks
            ChatModel.translate("a", true, in: app)
            var sent: [String] = []
            let choose = StripCard.choose
            defer { StripCard.choose = choose }
            StripCard.choose = { _, choose in
                sent.append(choose.answer)
                return true
            }
            let card = StripCard(app.sessions[0], app: app, fullScreen: false, heads: { NSView() }) { _ in }
            let buttons = { card.content?.allSubviews(of: CardButton.self) ?? [] }
            #expect(buttons().contains { $0.title == "Grid (Recommended)" })
            #expect(try await waitFor { buttons().allSatisfy(\.isEnabled) })
            told.translator = translator
            for asks in app.sessions[0].askWords { try await told.made(asks) }
            #expect(try await waitFor { buttons().contains { $0.title == "GRID (Recommended)" } })
            #expect(
                card.content?.allSubviews(of: NSTextField.self).map(\.stringValue)
                    .contains("WHICH LAYOUT SHOULD THE PAGE HAVE?") == true)
            let grid = try #require(buttons().first { $0.title == "GRID (Recommended)" })
            #expect(!grid.isEnabled)   // it may have moved under the pointer
            #expect(
                try await waitFor {
                    if sent.isEmpty { click(grid) }
                    return !sent.isEmpty
                })
            #expect(Set(sent) == ["Grid (Recommended)"])
        }

        /// The strip and a row quote the question. One in the reader's language takes the place of what the agent wrote.
        @Test func aRowQuotesTheQuestionInTheReadersLanguage() {
            let row = asks("a") { $0.worktreeId = "w" }
            #expect(row.askLine(mode: "needsYou")?.text == row.summary)
            #expect(row.askLine(mode: "needsYou", asks: { _ in "КАКОЙ?" })?.text == "КАКОЙ?")
            let items = StripModel.items([row], workspaces: [("w", "kelp", nil)], asks: { _ in "КАКОЙ?" })
            #expect(items.map(\.words) == ["КАКОЙ?"], "\(items)")
        }
    }
}
