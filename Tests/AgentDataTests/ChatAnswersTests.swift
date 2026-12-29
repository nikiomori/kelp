import Core
import Foundation
import Testing

@testable import AgentData

// What an agent asked stays in the chat with the user's answer, and its plan where it asks to start. The lines are the
// ones each program writes.

private func turns(_ path: String, _ lines: String) throws -> [SessionConversation.Turn] {
    let url = try chatScratch(path)
    try Data(lines.utf8).write(to: url)
    return try readChat(url).turns
}

/// A question's line, with what was offered.
func asked(_ question: String, _ answer: String?, _ offered: String? = nil) -> ChatNotice {
    var note = ChatNotice(.answered, question, more: offered)
    note.answer = answer
    return note
}

private let both = #"""
    [{"id":"limit","question":"Which limit?","options":[{"label":"Three","description":"As the server allows"},
    """#.trimmingCharacters(in: .newlines) + #"{"label":"Five","description":"Faster"}]},"#
    + #"{"id":"notes","question":"What goes in?","options":[{"label":"The cause"},{"label":"The fix"}]}]"#
private let bothInText = both.replacing("\"", with: "\\\"")
private let grok = "sessions/%2Fp/id/updates.jsonl", qwen = "projects/-p/chats/id.jsonl"

private func pi(_ message: String) -> String { #"{"type":"message","message":\#(message)}"# + "\n" }
private func piCall(_ name: String, _ sent: String) -> String {
    pi(#"{"role":"assistant","content":[{"type":"toolCall","id":"c","name":"\#(name)","arguments":\#(sent)}]}"#)
}
private func piResult(_ words: String, _ details: String = "{}") -> String {
    pi(
        #"{"role":"toolResult","toolCallId":"c","toolName":"ask","content":[{"type":"text","text":"\#(words)"}],"#
            + #""details":\#(details)}"#)
}
private func update(_ kind: String, id: String = "c", _ rest: String) -> String {
    #"{"method":"session/update","params":{"update":{"sessionUpdate":"\#(kind)","toolCallId":"\#(id)",\#(rest)}}}"#
        + "\n"
}
private let time = #""timestamp":"2026-12-28T12:00:00.000Z""#
private let grokAsks = update(
    "tool_call", #""rawInput":{"questions":\#(both)},"_meta":{"x.ai/tool":{"name":"ask_user_question"}}"#)
private let qwenAsks =
    #"{"type":"assistant",\#(time),"message":{"parts":[{"functionCall":{"id":"c","name":"ask_user_question","#
    + #""args":{"questions":\#(both)}}}]}}"# + "\n"
private func qwenResult(_ result: String) -> String {
    #"{"type":"tool_result",\#(time),"message":{"parts":[{"functionResponse":{"id":"c","response":{"output":"ok"}}}]},"#
        + #""toolCallResult":{"callId":"c",\#(result)}}"#
}
private let codexAsks =
    #"{"type":"response_item","payload":{"type":"function_call","name":"request_user_input","call_id":"c","#
    + #""arguments":"{\"questions\":\#(bothInText)}"}}"# + "\n"
private let claudeAsks =
    #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"c","#
    + #""name":"AskUserQuestion","input":{"questions":\#(both)}}]}}"# + "\n"
private func claudeResult(_ result: String) -> String {
    #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"c","content":"ok"}]},"#
        + #""toolUseResult":\#(result)}"# + "\n"
}

private let answers: [(agent: String, path: String, lines: String)] = [
    (
        "Claude Code", "c.jsonl",
        claudeAsks + claudeResult(#"{"answers":{"Which limit?":"Five","What goes in?":"The cause, The fix"}}"#)
    ),
    (
        "Codex", "c.jsonl",
        codexAsks + #"{"type":"retained_context","payload":{"type":"verified_answer","call_id":"c","questions":["#
            + #"{"question":"Which limit?\nFive: Faster","answer":"Five"}]}}"# + "\n"
            + #"{"type":"response_item","payload":{"type":"function_call_output","call_id":"c","output":"#
            + #""{\"answers\":{\"limit\":{\"answers\":[\"Five\"]},\"notes\":{\"answers\":[\"The cause\",\"The fix\"]}}}"}}"#
    ),
    (
        "Codex, in words of one's own", "c.jsonl",
        codexAsks + #"{"type":"response_item","payload":{"type":"function_call_output","call_id":"c","output":"#
            + #""{\"answers\":{\"limit\":{\"answers\":[\"None of the above\",\"user_note: Five\"]},"#
            + #"\"notes\":{\"answers\":[\"The cause\",\"user_note: The fix\"]}}}"}}"#
    ),
    (
        "oh-my-pi", "c.jsonl",
        piCall("ask", #"{"questions":\#(both)}"#)
            + piResult(
                "User answers:",
                #"{"answers":[{"name":"limit","question":"Which limit?","answer":"Five — Faster"},"#
                    + #"{"name":"notes","question":"What goes in?","answer":"The cause, The fix"}]}"#)
    ),
    (
        "Grok", grok,
        grokAsks
            + update(
                "tool_call_update",
                #""status":"completed","rawOutput":{"UserAnswered":{"answers":[{"question":"Which limit?","#
                    + #""picked":["Five"]},{"question":"What goes in?","picked":["The cause"],"typed":"The fix"}]}}"#)
    ),
    (
        "Qwen Code", qwen,
        qwenAsks
            + qwenResult(
                #""status":"success","resultDisplay":{"type":"ask_user_question_answers","answers":["#
                    + #"{"question":"Which limit?","answer":"Five"},"#
                    + #"{"question":"What goes in?","answer":"The cause, The fix"}]}"#)
    )
]

/// Each question has a line with its answer and what was offered, and the call that asked is no step.
@Test(arguments: answers)
func whatAnAgentAskedStaysWithTheAnswer(agent: String, path: String, lines: String) throws {
    let turns = try turns(path, lines)
    #expect(
        turns.map(\.note) == [
            asked("Which limit?", "Five", "Three: As the server allows\nFive: Faster"),
            asked("What goes in?", "The cause, The fix", "The cause\nThe fix")
        ])
    #expect(turns.allSatisfy { $0.role == .did && $0.steps == nil })
}

/// Codex's own models ask from a script. The file has no form then, only what was answered.
@Test func whatCodexAskedFromAScriptStaysToo() throws {
    func line(_ type: String, _ payload: String) -> String {
        #"{"type":"\#(type)",\#(time),"payload":{\#(payload)}}"# + "\n"
    }
    func script(_ id: String, _ name: String) -> String {
        line(
            "response_item",
            #""type":"custom_tool_call","call_id":"\#(id)","name":"exec","input":"await tools.\#(name)({cmd: \"ls\"})""#
        )
    }
    let given =
        #"{"question":"Which limit?\nFive: Faster","answer":"Five"},"#
        + #"{"question":"What goes in?","answer":"None of the above\nuser_note: The fix\nand why"}"#
    let turns = try turns(
        "c.jsonl",
        script("a", "message_user__request_user_input")
            + line("retained_context", #""type":"verified_answer","call_id":"exec-1","questions":[\#(given)]"#)
            + script("b", "exec_command"))
    #expect(
        turns.map(\.note) == [asked("Which limit?", "Five", nil), asked("What goes in?", "The fix\nand why", nil), nil])
    #expect(turns.last?.text == "Ran 1 command")
}

private let unanswered: [(agent: String, path: String, lines: String)] = [
    ("Claude Code", "c.jsonl", claudeAsks + claudeResult(#""User rejected tool use""#)),
    (
        "Codex", "c.jsonl",
        codexAsks + #"{"type":"response_item","payload":{"type":"function_call_output","call_id":"c","#
            + #""output":"request_user_input is unavailable in Default mode"}}"#
    ), ("oh-my-pi", "c.jsonl", piCall("ask", #"{"questions":\#(both)}"#) + piResult("Ask input was cancelled")),
    (
        "Grok", grok,
        grokAsks
            + update(
                "tool_call_update",
                #""status":"completed","rawOutput":{"UserAnswered":{"message":"User declined to answer"}}"#)
    ),
    ("Qwen Code", qwen, qwenAsks + qwenResult(#""status":"cancelled""#))
]

/// Questions closed without an answer were still said, and one that waits is asked by its card.
@Test(arguments: unanswered)
func aQuestionWithoutAnAnswerWasSaid(agent: String, path: String, lines: String) throws {
    #expect(try turns(path, lines).map(\.text) == ["Which limit?\n\nWhat goes in?"])
    let waits = lines.split(separator: "\n").first.map(String.init) ?? ""
    #expect(try turns(path, waits).isEmpty)
}

private let form =
    #"<form><p>Slots stay taken.</p><fieldset><legend>Which limit?</legend>"#
    + #"<label><input type='radio' name='limit' checked>Three</label><label><input type='radio' name='limit'>Five, "#
    + #"faster</label></fieldset>"#
private let another =
    #"<fieldset><legend>What goes in?</legend><label><input type='checkbox' name='in'>The cause"#
    + #"</label><label><input type='checkbox' name='in'>The fix</label></fieldset>"#
private let first = "Slots stay taken.", limits = "Three (Recommended)\nFive, faster"

/// Kelp answers oh-my-pi's form with a message, which closes it. The message is the answer, unless it says something
/// else than the form asked.
@Test(
    arguments: [
        (form, "Five, faster", [first, "Which limit? Five, faster"]),
        (
            form + another, "Which limit?\\nThree\\n\\nWhat goes in?\\nThe cause, The fix",
            [first, "Which limit? Three", "What goes in? The cause, The fix"]
        ), (form + another, "Leave it", [first + "\n\nWhich limit?\n\nWhat goes in?", "Leave it"]),
        (form, nil, [first + "\n\nWhich limit?\n\nGo on."])
    ] as [(String, String?, [String])])
func aFormAnsweredInKelpHasItsAnswer(form: String, message: String?, said: [String]) throws {
    let next = message.map { pi(#"{"role":"user","content":[{"type":"text","text":"\#($0)"}],"steering":true}"#) }
    let go = pi(#"{"role":"assistant","content":[{"type":"text","text":"Go on."}]}"#)
    let lines = piCall("ask", #"{"html":"\#(form)</form>"}"#) + piResult("Ask interrupted by message") + (next ?? go)
    let turns = try turns("c.jsonl", lines)
    #expect(turns.map(\.text) == said)
    #expect(turns.contains { $0.role == .user } == (message == "Leave it"))
    if message == "Five, faster" { #expect(turns.last?.note == asked("Which limit?", message, limits)) }
}

/// oh-my-pi's own words for an answer that isn't on the list, and for one that is, are left out of the answer.
@Test(arguments: [
    ("Other: At most four", "At most four"), ("Three — As the server allows, Other: Two", "Three, Two"),
    ("Five", "Five")
])
func anAnswerIsWithoutItsMeaning(came: String, answer: String) throws {
    let details = #"{"answers":[{"question":"Which limit?","answer":"\#(came)"}]}"#
    let turns = try turns("c.jsonl", piCall("ask", #"{"questions":\#(both)}"#) + piResult("User answers:", details))
    #expect(turns.map(\.note?.answer) == [answer])
}

// MARK: Copilot

private func copilot(_ events: [(type: String, data: String)]) throws -> [SessionConversation.Turn] {
    try turns(
        "session-state/id/events.jsonl",
        events.map { #"{"type":"\#($0.type)","data":\#($0.data),\#(time)}"# }.joined(separator: "\n"))
}
private func copilotCalls(_ name: String, _ sent: String) -> (type: String, data: String) {
    ("assistant.message", #"{"toolRequests":[{"toolCallId":"c","name":"\#(name)","arguments":\#(sent)}]}"#)
}
private func copilotAsks(_ message: String, _ fields: String) -> (type: String, data: String) {
    copilotCalls(
        "ask_user",
        #"{"message":"\#(message)","requestedSchema":{"type":"object","properties":{\#(fields)}}}"#)
}
private func copilotAnswers(_ detail: String?) -> (type: String, data: String) {
    let detail = detail.map { #","detailedContent":"User responded:\#($0)""# } ?? ""
    return ("tool.execution_complete", #"{"toolCallId":"c","success":true,"result":{"content":"ok"\#(detail)}}"#)
}

/// Copilot asks with a form: its message, and a field for each question, in the order they have in the file.
@Test func aCopilotsFormHasItsAnswers() throws {
    let fields =
        #""store":{"type":"string","enum":["a","b"],"enumNames":["Memory","Disk"]},"#
        + #""limit":{"type":"string","title":"Which limit?","oneOf":[{"const":"5","title":"Five"}]},"#
        + #""log":{"type":"boolean","title":"Keep a log?"},"#
        + #""in":{"type":"array","title":"What goes in?","items":{"type":"string","enum":["The cause","The fix"]}},"#
        + #""note":{"type":"string","title":"Anything else?"}"#
    let came =
        #"\nstore: Disk\nWhich limit?: Five\nKeep a log?: true\nWhat goes in?: The cause, The fix"#
        + #"\nAnything else?: No: it\nis done"#
    let turns = try copilot([copilotAsks("How should it work?", fields), copilotAnswers(came)])
    #expect(turns.first?.text == "How should it work?" && turns.first?.role == .agent)
    #expect(
        turns.dropFirst().map(\.note) == [
            asked("store", "Disk", "Memory\nDisk"), asked("Which limit?", "Five", "Five"),
            asked("Keep a log?", "Yes", "Yes\nNo"), asked("What goes in?", "The cause, The fix", "The cause\nThe fix"),
            asked("Anything else?", "No: it\nis done")
        ])
}

/// A form of one field asks what its message says.
@Test(arguments: [(#"\nLimit: Five"#, "Which limit? Five"), (nil, "Which limit?")] as [(String?, String)])
func aCopilotsQuestionIsItsMessage(came: String?, said: String) throws {
    let field = #""limit":{"type":"string","title":"Limit","enum":["Three","Five"]}"#
    #expect(try copilot([copilotAsks("Which limit?", field), copilotAnswers(came)]).map(\.text) == [said])
}

// MARK: Plans

private let plan = #"1. Free the slot\n2. Test it"#, planSaid = "1. Free the slot\n2. Test it"

/// The plan an agent submits is said there, and what the user wants changed in it is theirs.
@Test func aPlanIsSaidWhereItIsSubmitted() throws {
    let qwenPlan = #"{"functionCall":{"id":"c","name":"exit_plan_mode","args":{"plan":"\#(plan)"}}}"#
    #expect(
        try turns(qwen, #"{"type":"assistant",\#(time),"message":{"parts":[\#(qwenPlan)]}}"#).map(\.text) == [planSaid])
    let submits = copilotCalls("exit_plan_mode", #"{"summary":"\#(plan)","actions":["interactive"]}"#)
    let changed =
        #"{"toolCallId":"c","response":{"responseKind":"exit_plan_mode","approved":false,"feedback":"Shorter"}}"#
    let copilots = try copilot([submits, ("human_response.recorded", changed), copilotAnswers(nil)])
    #expect(copilots.map(\.text) == [planSaid, "Shorter"] && copilots.map(\.role) == [.agent, .user])
}

/// Grok submits its plan without a word of it: the plan is what it wrote into its file, which is none of the user's.
@Test func groksPlanIsSaidWhereItIsSubmitted() throws {
    var calls = 0
    func call(_ name: String, _ sent: String, came words: String?, _ output: String = "{}") -> String {
        calls += 1
        let began = #""rawInput":\#(sent),"_meta":{"x.ai/tool":{"name":"\#(name)"}}"#
        let content = #"[{"type":"content","content":{"type":"text","text":"\#(words ?? "")"}}]"#
        let ended = #""status":"completed","rawOutput":\#(output),"content":\#(content)"#
        return update("tool_call", id: "c\(calls)", began)
            + (words == nil ? "" : update("tool_call_update", id: "c\(calls)", ended))
    }
    func said(_ lines: String) throws -> [String] {
        try turns(grok, lines).filter { $0.role != .did }.map(\.text)
    }
    let file = #""file_path":"/h/sessions/%2Fp/id/plan.md""#
    let written = call("write", #"{\#(file),"content":"\#(plan)"}"#, came: "")
    let submitted = call("exit_plan_mode", "{}", came: nil)   // it waits for the user
    #expect(try turns(grok, written + submitted).map(\.text) == [planSaid])
    let revised = call(
        "exit_plan_mode", "{}", came: #"The user wants to revise the plan. The user said:\nTest it twice"#)
    let edited = call("search_replace", #"{\#(file),"old_string":"Test it","new_string":"Test it twice"}"#, came: "")
    #expect(
        try said(written + revised + edited + submitted) == [planSaid, "Test it twice", planSaid + " twice"])
    // The user may write in the plan before they approve it.
    let approved = call("exit_plan_mode", "{}", came: "Plan file", #"{"PlanReady":{"plan_content":"1. Test it"}}"#)
    let own = call("write", #"{"file_path":"/p/plan.md","content":"x"}"#, came: "")
    let all = try turns(grok, written + approved + own)
    #expect(all.first?.text == "1. Test it" && all.last?.files?.map(\.path) == ["/p/plan.md"])
}

/// Not all that Grok writes as the user's message is theirs. What they want changed in a plan is, also in one asked
/// before Grok was started again, and one that came amid a turn stands without the words for the model around it.
@Test(
    arguments: [
        (#""The user wants to revise the plan. The user said:\nTest it twice""#, true, "Test it twice"),
        (#""The user approved the plan. Implement the plan in plan.md.""#, true, nil),
        (
            #""The user sent a message while you were working:\nTest it","_meta":{"displayText":"Test it"}"#, false,
            "Test it"
        )
    ] as [(String, Bool, String?)])
func whatGrokWritesForTheUserIsTheirs(text: String, synthetic: Bool, said: String?) throws {
    let content = #""content":{"type":"text","text":\#(text)},"_meta":{"syntheticPrompt":\#(synthetic)}"#
    #expect(try turns(grok, update("user_message_chunk", content)).map(\.text) == [said].compactMap(\.self))
}

/// Grok keeps beside its chat whether it plans: from the prompt after /plan on, until its plan is approved or quit.
@Test(
    arguments: [("Pending", .plan), ("Active", .plan), ("ExitPending", nil), ("Inactive", nil), (nil, nil)]
        as [(String?, ChatSetup.Mode?)])
func whetherGrokPlansIsRead(state: String?, mode: ChatSetup.Mode?) throws {
    let url = try chatScratch(grok)
    try Data(grokAsks.utf8).write(to: url)
    if let state {
        try Data(#"{"state":"\#(state)"}"#.utf8).write(to: #require(ChatLines.planMode(beside: url)))
    }
    #expect(try readChat(url).setup?.mode == mode)
}
