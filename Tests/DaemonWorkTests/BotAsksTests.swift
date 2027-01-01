import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

// What a bot asks: Kelp's card answers it in OpenBot, and only what the card says whole gets Allow there.

private func asks(_ pending: String) throws -> [BotAsk] {
    BotAsk.all(in: try JSONDecoder().decode(JSONValue.self, from: Data(pending.utf8)), of: "Juno")
}

@Test func aBotsPermissionIsAnsweredWhereItShowsWhole() throws {
    func summary(_ approval: String) throws -> String {
        let ask = try #require(try asks(#"{"approvals":[{"requestId":"a",\#(approval)}]}"#).first)
        let words = Hooks.message(ask.notification, alreadyWaiting: false) ?? ""
        #expect((ask.kind == .elsewhere) == (words == "Juno needs you in OpenBot"))
        return words
    }
    #expect(try summary(#""kind":"command","command":"npm publish","cwd":"/x""#) == "Allow npm publish?")
    #expect(try summary(#""kind":"file-change","grantRoot":"/x/a.txt","cwd":"/x""#) == "Allow editing a.txt?")
    let elsewhere = "Juno needs you in OpenBot"
    #expect(try summary(#""kind":"command","command":"cd x\nrm -rf y""#) == elsewhere)
    #expect(try summary(#""kind":"command","command":"\#(String(repeating: "x", count: 200))""#) == elsewhere)
    #expect(try summary(#""kind":"command","command":null"#) == elsewhere)
    #expect(try summary(#""kind":"command","command":"ls","permissions":{"network":true}"#) == elsewhere)
    #expect(try summary(#""kind":"file-change","grantRoot":null"#) == elsewhere)
    #expect(try summary(#""kind":"permissions","reason":"Send a mail""#) == elsewhere)
}

@Test func aBotsQuestionKeepsItsParts() throws {
    // The one the turn waits on comes first, then what it asks beside it.
    let all = try asks(
        """
        {"prompts":[
          {"requestId":"old","detached":true,"questions":[{"id":"q","question":"Which?","options":null}]},
          {"requestId":"secret","requiresOpenBot":true,"questions":[]},
          {"requestId":"new","questions":[
            {"id":"build","question":"Which build?","options":[{"label":"Debug","description":"slow"},{"label":"Release"}]},
            {"id":"when","question":"When?","multiSelect":true,"options":[{"label":"Now"},{"label":"Mon, 9:00"},{"label":"Later"}]}
          ]}],
         "browserTakeovers":[{"requestId":"tab","requiresOpenBot":true}]}
        """)
    #expect(all.map(\.id) == ["secret", "new", "tab", "old"])
    #expect(all[0].kind == .elsewhere && all[2].kind == .elsewhere)
    #expect(Hooks.questions(all[1].notification)?.map(\.several) == [false, true])
    let given = try SessionPermissionWait.encoded(["Which build?": ["Release"], "When?": ["Now", "Mon, 9:00"]])
    #expect(all[1].answers(given) == ["build": ["Release"], "when": ["Now", "Mon, 9:00"]])
    // The user's own words go as they are, whatever question they come back under.
    #expect(all[3].answers(try SessionPermissionWait.encoded(["Which?": ["the, red one"]])) == ["q": ["the, red one"]])
}

/// More choices than a dialog holds come as lines of the question's own words.
@Test func choicesInAQuestionsWordsAreOffered() throws {
    let ask = try #require(
        try asks(
            #"""
            {"prompts":[{"requestId":"p","questions":[{"id":"choice","options":null,
             "question":"Which days?\n- Monday\n- Tuesday (busy)\n- Friday"}]}]}
            """#
        ).first)
    let question = try #require(Hooks.questions(ask.notification)?.first)
    #expect(question.question == "Which days?" && question.several)
    #expect(question.options.map(\.label) == ["Monday", "Tuesday", "Friday"])
    #expect(question.options.map(\.about) == ["", "busy", ""])
}

private let publish = #"{"requestId":"ask","kind":"command","command":"npm publish"}"#
private func which(_ id: String, _ options: String) -> String {
    #"{"requestId":"\#(id)","questions":[{"id":"q","question":"Which one?","options":\#(options)}]}"#
}

/// Allow and Deny on the chat's card go to OpenBot, and the question is gone with them.
@Test(.timeLimit(minutes: 1)) func allowOnABotsCardGoesToOpenBot() async throws {
    let rig = try await BotRig()
    defer { rig.d.stop() }
    try rig.openbot.turn("t1", of: "ada", from: 1)
    rig.door.waits("ada", publish, "approvals")
    let chat = try await rig.chat { $0.status == .waiting }
    #expect(chat.summary == "Allow npm publish?" && chat.asksPermission && chat.unread)
    #expect(try await rig.c.call(SessionChoose(id: chat.id, answer: "allow", question: chat.summary)))
    #expect(rig.d.sessions.existing(chat.id)?.snapshot.status == .working)
    try await waitFor { rig.door.asked.count == 1 }
    #expect(rig.door.asked == [#"POST ada/approvals/ask/respond {"decision":"accept"}"#])
    try await rig.chat { $0.status == .working }

    // Answered in OpenBot, the next one goes by itself.
    rig.door.waits("ada", publish.replacingOccurrences(of: "ask", with: "next"), "approvals")
    try await rig.chat { $0.status == .waiting }
    rig.door.waits("ada", nil)
    #expect(try await rig.chat { $0.status == .working }.summary == "")
    #expect(rig.door.asked.count == 1)
}

/// An answer given the moment the question shows is taken.
@Test(.timeLimit(minutes: 1)) func aBotsQuestionTakesAnAnswerAtOnce() async throws {
    let rig = try await BotRig()
    defer { rig.d.stop() }
    try rig.openbot.turn("t1", of: "ada", from: 1)
    let chat = try await rig.chat { $0.status == .working }
    for n in 1...20 {
        let ask = try #require(
            try asks(#"{"approvals":[\#(publish.replacingOccurrences(of: "ask", with: "ask\(n)"))]}"#).first)
        try rig.d.sessions.bots.show(ask, of: Bot(id: "ada", name: "Ada"), in: chat.id, rig.d.sessions)
        #expect(rig.d.sessions.permissions.answerPermission(chat.id, "allow"), "question \(n)")
    }
}

/// The phone lists a bot's chat under the bot's name, and its Allow goes to OpenBot too.
@Test(.timeLimit(minutes: 1)) func allowOnThePhoneGoesToOpenBot() async throws {
    let rig = try await BotRig(), phone = rig.d.sessions.phone
    defer { rig.d.stop() }
    try rig.openbot.turn("t1", of: "ada", from: 1)
    rig.door.waits("ada", publish, "approvals")
    let chat = try await rig.chat { $0.status == .waiting }
    let row = await phone.agent(try #require(await phone.session(chat.id)))
    #expect(row["agentName"] == "Ada" && row["agent"] == "openbot:ada" && row["ask"]?["kind"] == "permission")
    let sent: [String: JSONValue] = [
        "answer": "allow", "question": .string(chat.summary), "questionId": try #require(row["ask"]?["id"])
    ]
    let ask = PhoneBridge.Ask(n: 1, method: "POST", path: "agents/\(chat.id)/choose", body: .object(sent))
    #expect(await phone.answer(ask, from: "phone").body?["ok"] == true)
    try await waitFor { rig.door.asked == [#"POST ada/approvals/ask/respond {"decision":"accept"}"#] }
}

/// Words from a phone whose page didn't show yet that the bot asks don't answer it: they wait for its turn's end. Those
/// for the question it showed go to the bot.
@Test(.timeLimit(minutes: 1)) func wordsFromThePhoneWaitBehindWhatItDidntShow() async throws {
    let rig = try await BotRig(), phone = rig.d.sessions.phone
    defer { rig.d.stop() }
    try rig.openbot.turn("t1", of: "ada", from: 1)
    rig.door.waits("ada", publish, "approvals")
    let chat = try await rig.chat { $0.status == .waiting }
    func says(_ words: String, at shown: String) async {
        let sent: JSONValue = .object(["text": .string(words), "questionId": .string(shown)])
        let ask = PhoneBridge.Ask(n: 1, method: "POST", path: "agents/\(chat.id)/reply", body: sent)
        #expect(await phone.answer(ask, from: "phone").status == 204)
    }
    await says("and the docs", at: "")
    let row = try #require(rig.d.sessions.existing(chat.id)?.snapshot)
    #expect(row.status == .waiting && row.next == ["and the docs"] && rig.door.asked.isEmpty)
    await says("not yet", at: try #require(row.questionId))
    #expect(try await waitFor(5) { !rig.door.asked.isEmpty })
}

/// What the user writes instead of an answer turns the permission down and goes to the bot; to a question it is the
/// answer.
@Test(.timeLimit(minutes: 1)) func wordsAnswerWhatABotAsks() async throws {
    let rig = try await BotRig()
    defer { rig.d.stop() }
    try rig.openbot.turn("t1", of: "ada", from: 1)
    rig.door.waits("ada", publish, "approvals")
    let chat = try await rig.chat { $0.status == .waiting }
    _ = try await rig.c.call(SessionSend(id: chat.id, text: "only a dry run"))
    try await waitFor { rig.door.asked.count == 2 }
    #expect(rig.door.asked.first == #"POST ada/approvals/ask/respond {"decision":"decline"}"#)
    #expect(rig.door.asked.last?.contains("only a dry run") == true)

    rig.door.waits("ada", which("two", #"[{"label":"Red"},{"label":"Blue"}]"#))
    let asked = try await rig.chat { $0.status == .waiting }
    #expect(asked.choices == ["Red", "Blue"] && asked.summary == "Which one?")
    #expect(try await rig.c.call(SessionChoose(id: chat.id, answer: "Blue", question: "Which one?")))
    try await waitFor { rig.door.asked.count == 3 }
    #expect(rig.door.asked.last == #"POST ada/prompts/two/answer {"answers":{"q":["Blue"]}}"#)
    // What is written after the answer is a message, not a second answer.
    _ = try await rig.c.call(SessionSend(id: chat.id, text: "thanks"))
    try await waitFor { rig.door.asked.count == 4 }
    #expect(rig.door.asked.last?.hasPrefix("POST ada/messages") == true)

    rig.door.waits("ada", which("three", "null"))
    try await rig.chat { $0.status == .waiting }
    _ = try await rig.c.call(SessionSend(id: chat.id, text: "a green one"))
    try await waitFor { rig.door.asked.count == 5 }
    #expect(rig.door.asked.last == #"POST ada/prompts/three/answer {"answers":{"q":["a green one"]}}"#)
}

/// What only OpenBot takes an answer to stays asked while words go to the bot, and so does what it turned out to be.
@Test(.timeLimit(minutes: 1)) func whatOnlyOpenBotAnswersStaysAsked() async throws {
    let rig = try await BotRig()
    defer { rig.d.stop() }
    try rig.openbot.turn("t1", of: "ada", from: 1)
    rig.door.waits("ada", #"{"requestId":"tab","requiresOpenBot":true}"#, "browserTakeovers")
    let chat = try await rig.chat { $0.status == .waiting }
    #expect(chat.summary == "Ada needs you in OpenBot" && !chat.asksPermission && chat.choices == nil)
    _ = try await rig.c.call(SessionSend(id: chat.id, text: "skip that page"))
    try await waitFor { rig.door.asked.count == 1 }
    try await rig.look()
    #expect(rig.d.sessions.existing(chat.id)?.snapshot.status == .waiting)

    rig.door.waits("ada", publish, "approvals")
    try await rig.chat { $0.summary == "Allow npm publish?" }
    rig.door.refuse(403, "Only the owner can approve this.")
    #expect(try await rig.c.call(SessionChoose(id: chat.id, answer: "allow", question: "Allow npm publish?")))
    try await rig.chat { $0.summary == "Ada needs you in OpenBot" }
}
