import Core
import Foundation
import Testing

/// What the permission hook tells the agent for Kelp's answer. This Session allows and hands back the agent's own
/// offers, each kept for this session only, even one that would have saved a rule in the project's settings; an
/// answer Kelp doesn't know denies.
@Test(
    arguments: [
        ("allow", nil, #"{"behavior":"allow"}"#),
        ("deny", nil, #"{"behavior":"deny","message":"Denied in Kelp"}"#),
        ("later", nil, #"{"behavior":"deny","message":"Denied in Kelp"}"#),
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
