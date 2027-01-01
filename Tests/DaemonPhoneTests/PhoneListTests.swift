import Agents
import Core
import CorePhone
import CoreUsage
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// An agent that offers This Session tells the phone what it would allow; its plan goes with each step's state.
@Test func aPhoneSeesThisSessionAndThePlan() throws {
    var s = Session(cwd: "/", command: "claude", agent: "claude", status: .waiting, summary: "Allow Bash: npm test?")
    (s.allowsForSession, s.questionId) = ("npm test commands", UUID().uuidString)
    s.plan = SessionPlan([.init("Read the test", .done), .init("Fix the retry", .now), .init("Run it", .todo)])
    let agent = PhoneAgent.from(s, name: "", project: "", workspace: "")
    #expect(agent["ask"]?["session"]?.string == "npm test commands")
    #expect(
        agent["plan"]
            == .array([
                .object(["text": "Read the test", "state": "done"]), .object(["text": "Fix the retry", "state": "now"]),
                .object(["text": "Run it", "state": "todo"])
            ]))
    s.allowsForSession = nil
    s.plan = nil
    let plain = PhoneAgent.from(s, name: "", project: "", workspace: "")
    #expect(plain["ask"]?["session"] == nil && plain["plan"] == .null)
}

/// Why the agent's request to the model fails, how many times it did, and when it is sent again.
@Test func aPhoneSeesThatARequestFails() {
    var s = Session(cwd: "/", command: "kilo", agent: "kilo", status: .working)
    func told() -> JSONValue? { PhoneAgent.from(s, name: "", project: "", workspace: "")["failing"] }
    #expect(told() == .null)
    s.failing = .init(why: "Rate limited", times: 3, again: Date(timeIntervalSince1970: 0))
    #expect(told() == .object(["why": "Rate limited", "times": 3, "again": "1970-01-01T00:00:00.000Z"]))
    s.failing = .init(why: "Rate limited")
    #expect(told() == .object(["why": "Rate limited", "times": .null, "again": .null]))
}

/// A question read off the agent's screen goes with the command it is about, whole, and what else the agent says. One
/// that a command brought up says that what is typed is a message.
@Test func aPhoneSeesTheCommandAQuestionIsAbout() {
    var s = Session(cwd: "/", command: "grok", agent: "grok", status: .waiting, summary: "Write notes")
    (s.choices, s.asksWhole, s.asksNote) = (["Yes", "No"], "touch a &&\nls", "Not reviewed")
    let ask = PhoneAgent.from(s, name: "", project: "", workspace: "")["ask"]
    #expect(ask?["whole"]?.string == "touch a &&\nls" && ask?["note"]?.string == "Not reviewed")
    #expect(ask?["choices"] == .array(["Yes", "No"]) && ask?["takesMessages"] == nil)
    let told = PhoneAgent.from(s, name: "", project: "", workspace: "", takesMessages: true)["ask"]
    #expect(told?["takesMessages"]?.bool == true)
}

/// This Session from the phone: refused while the agent offers none, and with an offer it picks the agent's answer
/// kept for this chat, as Kelp's own card does.
@Test func aPhoneAllowsForThisSessionOnlyWhereOffered() async throws {
    let script = #"""
        stty -icanon -echo; o=("Yes" "Yes, and don't ask again for this command in this session" "No"); c=0
        draw(){ printf '\e[2J\e[HDo you want to proceed?\n'; for i in "${!o[@]}"; do
          if ((i==c)); then printf '\xe2\x9d\xaf %d. %s\n' $((i+1)) "${o[i]}"; else printf '  %d. %s\n' $((i+1)) "${o[i]}"; fi
        done; }
        draw
        while IFS= read -rsn1 k; do
          if [[ $k == $'\e' ]]; then read -rsn2 r; [[ $r == "[B" ]] && c=$(((c+1)%${#o[@]})); draw
          elif [[ -z $k ]]; then echo "PICKED $((c+1))"; break; fi
        done; sleep 30
        """#
    let p = try daemon(agents: [AgentManifest(id: "menu", name: "Menu", command: "/bin/bash", args: ["-c", script])])
    defer { p.d.stop() }
    _ = try await p.c.call(SettingsSet(key: SettingKeys.phoneRelay.key, value: .string("http://127.0.0.1:9/")))
    #expect(try await waitFor { try await p.c.call(PhoneStatus()).relay != nil })
    let link = try #require(try await p.c.call(PhonePair()).link)
    let invitation = Phone(
        bridge: p.d.sessions.phone, key: try key(String(try #require(link.split(separator: ".").last))))
    var n = Double(Int64(Date().timeIntervalSince1970 * 1000) * 4096)
    let phone = try await invitation.paired("Phone", n: n)
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, agent: "menu"))
    #expect(try await waitFor(5) { try await p.c.call(SessionRead(id: s.id)).contains("3. No") })
    let live = try #require(p.d.sessions.existing(s.id))
    func choose() async throws -> JSONValue? {
        n += 1
        let ask = try await phone.ask("GET", "agents/\(s.id)", n: n).body?["ask"]
        let question: JSONValue = ask?["text"] ?? .null, questionId: JSONValue = ask?["id"] ?? .null
        let sent = JSONValue.object(["answer": .string("session"), "question": question, "questionId": questionId])
        n += 1
        return try await phone.ask("POST", "agents/\(s.id)/choose", sent, n: n).body?["ok"]
    }
    live.hook(.waiting, message: "Allow npm test?")
    #expect(try await choose() == .bool(false), "no offer")
    live.hook(.working)
    live.hook(.waiting, message: "Allow npm test?", allows: "npm test commands")
    #expect(try await choose() == .bool(true))
    #expect(try await waitFor(10) { try await p.c.call(SessionRead(id: s.id)).contains("PICKED 2") })
}

/// The list's foot: each agent's fullest limit, the fullest first, as the sidebar's foot shows it by its settings, with
/// that limit's window in hours where Kelp can tell it.
@Test(
    arguments: [
        ([String](), false, "codex 80 168h|claude 41 168h|gemini 7 24h|cursor 3"),
        (["codex"], false, "claude 41 168h|gemini 7 24h|cursor 3"),
        (["claude", "codex", "cursor", "gemini"], false, "codex 80 168h|claude 41 168h|gemini 7 24h|cursor 3"),
        ([], true, "codex 80 168h")
    ] as [([String], Bool, String)])
func thePhonesFootShowsEachAgentsFullestLimit(hidden: [String], fullestOnly: Bool, shown: String) {
    let now = 1_800_000_000.0
    var usage = UsageGet.Result(
        claude: [],
        codex: [
            .init(
                observedAt: now, primaryUsedPercent: 95, primaryResetsAt: now - 60,   // reset already: empty
                secondaryUsedPercent: 80, secondaryResetsAt: now + 3600)
        ])
    usage.plans = [
        "claude": [.init(kind: "session", percent: 12, resets: nil), .init(kind: "week", percent: 40.6, resets: nil)],
        "gemini": [.init(kind: "day", percent: 7, resets: nil)],
        "kiro": [.init(kind: "month", percent: 0, resets: nil)],
        "cursor": [.init(kind: "Auto", percent: 3, resets: nil)]   // no window Kelp can tell: none sent
    ]
    let rows = PhoneLimits.shares(usage, hidden: hidden, fullestOnly: fullestOnly, name: { $0 }, now: now)
    let said = rows.map { row in
        let window = row["window"]?.int.map { " \($0 / 3600)h" } ?? ""
        return "\(row["agent"]?.string ?? "") \(row["share"]?.int ?? -1)\(window)"
    }
    #expect(said.joined(separator: "|") == shown)
}

@Test(arguments: [("Claude Code", "Claude"), ("GitHub Copilot CLI", "Copilot"), ("Amp", "Amp")])
func thePhonesFootNamesAgentsAsTheSidebarDoes(name: String, short: String) {
    #expect(PhoneLimits.short(name) == short)
}
