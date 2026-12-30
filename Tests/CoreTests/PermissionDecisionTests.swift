import Core
import Foundation
import Testing

/// What the permission hook tells the agent for Kelp's answer. This Session allows and hands back the agent's own
/// offers, each kept for this session only, even one that would have saved a rule in the project's settings; a No that
/// ends the turn says so too, as the agent's menu means it; an answer Kelp doesn't know denies.
@Test(
    arguments: [
        ("allow", nil, #"{"behavior":"allow"}"#),
        ("deny", nil, #"{"behavior":"deny","message":"Denied in Kelp"}"#),
        ("later", nil, #"{"behavior":"deny","message":"Denied in Kelp"}"#),
        ("stop", nil, #"{"behavior":"deny","interrupt":true,"message":"Denied in Kelp"}"#),
        (
            "session",
            [
                .obj([
                    "type": "addRules", "behavior": "allow", "destination": "localSettings",
                    "rules": .array([.obj(["toolName": "Bash", "ruleContent": "npm test:*"])])
                ]),
                .obj(["type": "setMode", "mode": "acceptEdits", "destination": "session"])
            ],
            #"{"behavior":"allow","updatedPermissions":[{"behavior":"allow","destination":"session","#
                + #""rules":[{"ruleContent":"npm test:*","toolName":"Bash"}],"type":"addRules"},"#
                + #"{"destination":"session","mode":"acceptEdits","type":"setMode"}]}"#
        ),
        ("session", nil, #"{"behavior":"allow","updatedPermissions":[]}"#)
    ] as [(String, [JSONValue]?, String)])
func thePermissionHookSaysKelpsAnswer(answer: String, offers: [JSONValue]?, decision: String) throws {
    #expect(try SessionPermissionWait.decision(answer, offers: offers) == decision)
}

/// The answers to several questions go back with what was asked, by each question's words; answers to an unknown input
/// allow nothing.
@Test func theQuestionHookHandsBackTheAnswers() throws {
    let answer = try SessionPermissionWait.encoded(["Which \"one\"?": ["macOS", "Linux"], "Why?": ["{fast}"]])
    let asked = JSONValue.obj(["questions": .array([.obj(["question": "Why?"])])])
    #expect(
        try SessionPermissionWait.decision(answer, offers: nil, input: asked)
            == #"{"behavior":"allow","updatedInput":{"answers":{"Which \"one\"?":"macOS, Linux","Why?":"{fast}"},"#
            + #""questions":[{"question":"Why?"}]}}"#)
    #expect(try SessionPermissionWait.decision(answer, offers: nil).contains("deny"))
}

/// Claude Code takes a yes to its plan only with the plan handed back. Any other yes leaves out what was asked.
@Test(arguments: [
    ("ExitPlanMode", #"{"behavior":"allow","updatedInput":{"plan":"Three steps"}}"#), ("Bash", #"{"behavior":"allow"}"#)
])
func aYesToAPlanHandsThePlanBack(tool: String, decision: String) throws {
    let asked = JSONValue.obj(["plan": "Three steps"])
    #expect(try SessionPermissionWait.decision("allow", offers: nil, tool: tool, input: asked) == decision)
}
