import Core
import Foundation
import Testing

@testable import Agents

private func task(_ id: String, _ type: String = "shell", _ command: String = "npm test") -> JSONValue {
    .obj(["id": .string(id), "type": .string(type), "status": "running", "command": .string(command)])
}

/// Claude Code wakes the agent when a command it started in the background ends: until then the turn isn't over. A
/// server it leaves running ends nothing: what listens on a port, or follows what never ends. A test run is waited for
/// even while it serves its pages, and a watch that ends (`gh … --watch`) like any other command.
@Test(arguments: [
    ("npm test", false, true), ("gh pr checks 31 --watch", false, true), ("gh run watch 7", false, true),
    ("npm run dev", true, false), ("npm run dev", false, true),   // a server before it opened its port
    ("npx playwright test", true, true), ("make -s test", true, true),
    ("tail -f build.log", false, false), ("kubectl logs -f api", false, false), ("docker compose up", false, false),
    ("docker compose up -d", false, true)
])
func stopWaitsForWhatEndsButNotForAServer(command: String, listening: Bool, awaited: Bool) {
    var t = TurnEnd()
    let (verdict, running) = t.stop(
        [task("b1", "shell", command)], goal: nil, serving: listening ? [command] : [])
    #expect(verdict == (awaited ? .command(command) : .done) && running == [command])
}

/// A Monitor wakes the agent on each event and when its command ends, so the agent waits for it.
@Test func stopWaitsForAMonitor() {
    var t = TurnEnd()
    #expect(
        t.stop([task("m1", "monitor", "tail -f ci.log | grep -m1 done")], goal: nil).0
            == .command(
                "tail -f ci.log | grep -m1 done"))
}

/// Publishing a page starts a monitor of Claude Code's own that follows the page for the rest of the session. It runs
/// no command and wakes the agent only if someone comments, so the turn is over.
@Test func stopDoesNotWaitForAPagesLiveUpdates() {
    var t = TurnEnd()
    let follows: JSONValue = .obj([
        "id": "snsium201", "type": "monitor", "status": "running",
        "description":
            "live updates for artifact https://claude.ai/artifact/Abc123 (auto-armed on publish)"
    ])
    #expect(t.stop([follows], goal: nil).0 == .done)
}

/// A command still running at the next Stop, after a prompt typed meanwhile, is still waited for.
@Test func aCommandStillRunningAfterAWholeTurnIsStillAwaited() {
    var t = TurnEnd()
    for _ in 0..<2 {
        let (v, running) = t.stop([task("y", "shell", "./ci-wait.sh")], goal: nil)
        #expect(v == .command("./ci-wait.sh") && running == ["./ci-wait.sh"])
    }
}

@Test func stopWithAnOpenGoalGoesOn() {
    var t = TurnEnd()
    let open = GoalStatus(met: false, condition: "tests pass", id: "1")
    #expect(t.stop([], goal: open).0 == .goal("tests pass"))
    #expect(t.stop([], goal: GoalStatus(met: true, condition: "tests pass", id: "2")).0 == .done)
}

@Test func lastGoalStatusIsReadFromTheTranscriptsTail() {
    // Lines as Claude Code 2.1 writes them; the first is cut, as a tail's first line is.
    let tail = """
        ment","attachment":{"type":"goal_status","met":false}}
        {"type":"attachment","uuid":"u1","attachment":{"type":"goal_status","met":false,"sentinel":true,"condition":"a.txt exists"}}
        {"type":"assistant","message":{"content":"goal_status is a word here"}}
        {"type":"attachment","uuid":"u2","attachment":{"type":"goal_status","met":true,"condition":"a.txt exists","reason":"it does"}}
        {"type":"system","subtype":"stop_hook_summary"}
        """
    #expect(GoalStatus.last(in: tail) == GoalStatus(met: true, condition: "a.txt exists", id: "u2"))
    #expect(GoalStatus.last(in: "{\"type\":\"user\"}") == nil)
    // One Claude gave up on is settled too.
    let failed = #"{"type":"attachment","uuid":"u3","attachment":{"type":"goal_status","met":false,"failed":true}}"#
    #expect(GoalStatus.last(in: failed)?.met == true)
}

/// A turn that ends by asking the user is over, whatever still runs. Only its last paragraph counts: a question it
/// answered itself further up, a link's query or code isn't one.
@Test(arguments: [
    ("The tests are running.\n\nWhich do you pick for F1? I recommend 1A 2A.", true),
    ("Open:\n- **Should I merge #449 once CI is green?**\n", true), ("Запушить ветку в GitHub?", true),
    ("プッシュしますか？", true), ("Shall I run this?\n\n```sh\nmake test\n```", true),
    ("The suites are still running; screenshots come next.", false), ("", false),
    ("Why did it fail? The port was taken.\n \nI'll go on when the build ends.", false),
    ("It's at http://localhost:3000/?tab=1 now.", false), ("Waiting for:\n\n```\ngrep 'a? b'\n```", false)
])
func aTurnAsksWhenItsLastParagraphDoes(reply: String, asks: Bool) {
    #expect(TurnEnd.asks(reply) == asks)
}

/// Of several commands the agent waits for, the next takes the place of one that needs no waiting: servers aren't
/// among them, nor is one that ended meanwhile. An update hands them over; a kelpd from before had none to hand over.
@Test func stopKeepsEveryCommandItWaitsFor() throws {
    var t = TurnEnd()
    let tasks = [
        task("a", "shell", "npm run dev"), task("b", "shell", "tail -f x.log"), task("c", "shell", "make lint"),
        task("d", "shell", "npm test"), task("m", "monitor", "watch-ci")
    ]
    #expect(t.stop(tasks, goal: nil).0 == .command("npm run dev"))
    #expect(t.ended(["c"]) == ["make lint"])
    var next = try JSONDecoder().decode(TurnEnd.self, from: JSONEncoder().encode(t))
    #expect([next.nextAwaited(), next.nextAwaited(), next.nextAwaited()] == ["npm test", "watch-ci", nil])
    #expect(t.stop([task("a")], goal: nil).0 == .command("npm test") && t.nextAwaited() == nil)   // a Stop says anew
    var older = try JSONDecoder().decode(TurnEnd.self, from: Data(#"{"shells":{"a":"npm test"}}"#.utf8))
    #expect(older.nextAwaited() == nil && older.ended(["a"]) == ["npm test"])
}

/// The row and the chat say why a request failed in its own words. Qwen Code has them in brackets.
@Test(arguments: [
    ("API Error: 500 Overloaded", "API Error: 500 Overloaded"), ("[API Error: 401 Wrong key.]", "401 Wrong key.")
])
func aFailureIsSaidInItsWords(message: String, said: String) {
    #expect(Hooks.failure(.obj(["notification_type": "stop_failure", "message": .string(message)])) == said)
}
