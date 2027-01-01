import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// A permission whose agent offers to stop asking says what This Session allows, until the question is over; This
/// Session goes to the question's waiting hook as "session", which the hook hands back as the agent's offers, kept
/// for this session (`SessionPermissionWait.decision`).
@Test func thisSessionGoesToTheWaitingHook() async throws {
    let w = try daemon(agents: [AgentManifest(id: "claude-like", name: "Agent", command: "/bin/cat")])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "claude-like"))
    let c = w.c, id = s.id
    func row() async throws -> Session? { try await c.call(SessionList()).first { $0.id == id } }
    let offer = JSONValue.obj([
        "type": "addRules", "behavior": "allow", "destination": "localSettings",
        "rules": .array([.obj(["toolName": "Bash", "ruleContent": "npm test:*"])])
    ])
    _ = try await c.call(
        "session.hook",
        .obj([
            "id": .string(id), "event": "waiting", "hook_event_name": "PermissionRequest",
            "notification": .obj([
                "notification_type": "permission_request", "tool_name": "Bash",
                "tool_input": .obj(["command": "npm test"]), "permission_suggestions": .array([offer])
            ])
        ]))
    #expect(try await waitFor { try await row()?.allowsForSession == "npm test commands" })
    let waiting = Task { try await c.call(SessionPermissionWait(id: id)) }
    #expect(try await waitFor(5) { w.d.sessions.permissions.waits.withLock { $0[id] != nil } })
    #expect(try await c.call(SessionChoose(id: id, answer: "session", question: "Allow npm test?")))
    #expect(try await waiting.value == "session")
    _ = try await c.call("session.hook", .obj(["id": .string(id), "event": "working"]))
    #expect(try await waitFor { try await row()?.allowsForSession == nil })
}

/// With no hook waiting (Codex shows its menu after its hook), This Session picks the menu's answer that is kept for
/// this chat, walking the cursor down to it. A menu whose only "don't ask again" is saved for good isn't answered. So
/// it is whether Kelp has read the menu by itself before (`isRead`) or not.
@Test(arguments: [false, true]) func thisSessionPicksOnlyAnAnswerKeptForTheChat(isRead: Bool) async throws {
    let menus: [(options: [String], picked: Int?)] = [
        (["Yes, proceed (y)", "Yes, and don't ask again for these files (a)", "No (esc)"], 2),
        (["Yes", "Yes, allow all edits during this session (shift+tab)", "No"], 2),
        (["Yes", "Yes, and don't ask again for npm test commands in /p", "No"], nil)
    ]
    let p = try daemon(
        agents: menus.enumerated().map { n, menu in
            AgentManifest(id: "menu\(n)", name: "Menu", command: "/bin/bash", args: ["-c", script(menu.options)])
        })
    defer { p.d.stop() }
    let c = p.c
    for (n, menu) in menus.enumerated() {
        let s = try await c.call(SessionCreate(cwd: p.root.path, agent: "menu\(n)"))
        func screen() async throws -> String { try await c.call(SessionRead(id: s.id)) }
        #expect(try await waitFor(5) { try await screen().contains("\(menu.options.count). ") })
        if isRead {
            #expect(
                try await waitFor(10) { p.d.sessions.existing(s.id)?.snapshot.choices?.count == menu.options.count })
        }
        guard let picked = menu.picked else {
            #expect(try await c.call(SessionChoose(id: s.id, answer: "session")) == false, "\(menu)")
            continue
        }
        // Refused, with nothing pressed, while the menu Kelp read last is half drawn.
        #expect(try await waitFor(5) { try await c.call(SessionChoose(id: s.id, answer: "session")) }, "\(menu)")
        #expect(try await waitFor(10) { try await screen().contains("PICKED \(picked)") })
    }
}

/// A program that shows `options` as a menu, moves its cursor with the arrows and says which one Return picked.
private func script(_ options: [String]) -> String {
    let list = options.map { "'\($0.replacingOccurrences(of: "'", with: #"'\''"#))'" }.joined(separator: " ")
    return """
        stty -icanon -echo; o=(\(list)); c=0
        draw(){ printf '\\e[2J\\e[HDo you want to proceed?\\n'; for i in "${!o[@]}"; do
          if ((i==c)); then printf '\\xe2\\x9d\\xaf %d. %s\\n' $((i+1)) "${o[i]}"; else printf '  %d. %s\\n' $((i+1)) "${o[i]}"; fi
        done; }
        draw
        while IFS= read -rsn1 k; do
          if [[ $k == $'\\e' ]]; then read -rsn2 r; [[ $r == "[B" ]] && c=$(((c+1)%${#o[@]})); draw
          elif [[ -z $k ]]; then echo "PICKED $((c+1))"; break; fi
        done; sleep 30
        """
}
