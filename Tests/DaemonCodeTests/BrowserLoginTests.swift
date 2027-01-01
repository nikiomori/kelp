import Agents
import Core
import CoreEvents
import Foundation
import TestSupport
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

private let bot = AgentManifest(id: "bot", name: "Bot", command: "/bin/sh", args: ["-c", "cat"])
private func summary(_ w: World, _ id: String) throws -> String { try w.d.store.session(id)?.summary ?? "" }

/// A site the user allowed covers its subdomains, never a name that only ends the same way, and only web addresses.
@Test(arguments: [
    ("x.com", "x.com"), ("https://mobile.x.com/home", "x.com"), ("www.x.com/elonmusk", "x.com"),
    ("evilx.com", nil), ("x.com.evil.io", nil), ("http://localhost:3000", nil), ("file:///x.com", nil)
])
func aSiteCoversItsSubdomainsOnly(address: String, covered: String?) {
    let list = AgentSites.adding("x.com", chat: "read x posts", to: [])
    #expect(AgentSites.site(of: address).flatMap { AgentSites.allowed($0, in: AgentSites.entries(list)) } == covered)
}

/// A login question names its site, read back by the card that answers it; any other question names none.
@Test(arguments: [
    (AgentSites.question(agent: "Demo Agent", site: "x.com"), "x.com"),
    (AgentSites.question(agent: "Claude Code", site: "mobile.x.com"), "mobile.x.com"),
    ("Allow changing 3 rows of orders in shop?", nil), ("On its page: Sign in", nil)
])
func aLoginQuestionNamesItsSite(question: String, site: String?) {
    #expect(AgentSites.asked(question) == site)
}

/// Allow keeps the site for every agent in every project, so the question says that, not only the agent asking.
@Test func theLoginQuestionSaysItIsForEveryAgent() {
    let question = AgentSites.question(agent: "Demo Agent", site: "x.com")
    #expect(question.contains("every other agent") && question.contains("every project"))
    #expect(AgentSites.asked(question) == "x.com")
}

/// An agent gets the user's login only on a site they allowed. `--shared` asks on its row; no answer says nobody
/// answered; a Deny isn't asked again until the turn ends; Allow adds the site, and after that a plain open gets the
/// login with no question.
@Test func anAgentGetsTheUsersLoginOnlyWhereTheyAllowedIt() async throws {
    let w = try await world(agents: [bot])
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let agent = try await w.c.call(SessionCreate(worktreeId: wt.id, agent: "bot"))
    let relay = BrowserRelay.of(w.d), permissions = w.d.sessions.permissions
    let question = AgentSites.question(agent: "Bot", site: "x.com")   // its own name, from its file
    /// Whether kelpd waits on the question now, with the row saying it. Not the row alone: after an answer it may
    /// still show the question before.
    func asked() throws -> Bool {
        let waits = permissions.kelpWaits.withLock { $0[agent.id]?.count == 1 }
        return try waits && summary(w, agent.id) == question
    }
    func login(_ url: String, shared: Bool = false) async throws -> JSONValue? {
        try await relay.login(["url": .string(url), "shared": .bool(shared)], driver: (agent.id, nil), asker: nil)
    }
    #expect(try await login("x.com") == nil)   // not allowed: a page of its own, nobody asked

    let cutShort = Task { try await login("x.com", shared: true) }
    #expect(try await waitFor { try asked() })
    #expect(permissions.answerKelp(agent.id, question: nil, PermissionWaits.askerGone))   // its tool's time ran out
    do {
        _ = try await cutShort.value
        Issue.record("a command cut short got the login")
    } catch { #expect("\(error)".contains("ended before the user answered")) }

    let unanswered = Task { try await login("x.com", shared: true) }   // asked again: no Deny was heard
    #expect(try await waitFor { try asked() })
    #expect(permissions.answerKelp(agent.id, question: nil, nil))   // its ten minutes ran out
    do {
        _ = try await unanswered.value
        Issue.record("an unanswered question let the agent in")
    } catch { #expect("\(error)".contains("Nobody answered") && "\(error)".contains("go on without it")) }
    permissions.endKelpQuestions(agent.id)

    let denied = Task { try await login("x.com", shared: true) }
    #expect(try await waitFor { try asked() })
    #expect(permissions.answerKelp(agent.id, question: nil, "deny"))
    let no = await #expect(throws: RPCError.self) { try await denied.value }
    #expect(no?.message.hasSuffix("didn't let you use their login on x.com: go on without it.") == true)
    await #expect(throws: RPCError.self) { try await login("x.com", shared: true) }   // not asked again this turn
    permissions.endKelpQuestions(agent.id)   // the turn ends

    let allowed = Task { try await login("https://x.com/home", shared: true) }
    #expect(try await waitFor { try asked() })
    // An answer names the login question's run: another site's, or a question worded like it, answers nothing.
    #expect(!permissions.answerKelp(agent.id, question: nil, "allow", run: AgentSites.run("evil.com")))
    #expect(permissions.answerKelp(agent.id, question: nil, "allow", run: AgentSites.run("x.com")))
    #expect(try await allowed.value == "x.com")
    #expect(AgentSites.entries(w.d.settings[SettingKeys.agentSites]).map(\.site) == ["x.com"])
    #expect(try await login("mobile.x.com") == "x.com")   // allowed now: at once, no question

    // A page driven from an ssh host never gets the login, even on a site in the list.
    let fromHost = try await HostBrowser.$page.withValue(.object(["host": "box"])) {
        let plain = try await login("x.com")
        do { _ = try await login("x.com", shared: true) } catch { return (plain, "\(error)") }
        return (plain, "")
    }
    #expect(fromHost.0 == nil && fromHost.1.contains("stays on this Mac"))
}

/// `kelp browser login`: the app says which password needs the user's answer, the agent's row asks for it, and only
/// their Allow sends the command again, naming that password. What the caller claims was allowed doesn't count.
@Test func aSavedPasswordIsAskedForOnTheAgentsRow() async throws {
    let w = try await world(agents: [bot])
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let agent = try await w.c.call(SessionCreate(worktreeId: wt.id, agent: "bot"))
    let relay = BrowserRelay.of(w.d), permissions = w.d.sessions.permissions
    let ask = JSONValue.object(["site": "shop.example", "origin": "https://shop.example", "user": "sam"])
    // The app's window, which wants every password asked for.
    let allowed = OSAllocatedUnfairLock<[JSONValue?]>(initialState: [])
    w.c.onEvent = { [c = w.c] event in
        guard let event = event as? UIBrowserEvent else { return }
        let claim = event.args?["allowed"]
        allowed.withLock { $0.append(claim) }
        c.notify(UIBrowserReply(request: event.request, result: claim == nil ? .object(["ask": ask]) : "signed in"))
    }
    _ = try await w.c.call(UIPublish(state: ShownUI()))
    func login(from session: String? = nil) async throws -> JSONValue {
        let call = UIBrowser(
            action: .login, args: .object(["account": "1", "allowed": ask]), worktreeId: wt.id)
        return try await Sessions.$asker.withValue(session ?? agent.id) { try await call.handle(relay, conn: 0) }
    }
    let question = "Let agents sign in to shop.example as sam?"
    func asked() throws -> Bool {
        let waits = permissions.kelpWaits.withLock { $0[agent.id]?.count == 1 }
        return try waits && summary(w, agent.id) == question
    }

    let denied = Task { try await login() }
    #expect(try await waitFor { try asked() })
    #expect(try w.d.store.session(agent.id)?.asksPermission == true)   // so every place offers Allow and Deny
    #expect(permissions.answerKelp(agent.id, question: nil, "deny"))
    let no = await #expect(throws: RPCError.self) { try await denied.value }
    #expect(no?.message == "The user didn't let you sign in to shop.example: go on without it.")
    await #expect(throws: RPCError.self) { try await login() }   // not asked again this turn
    #expect(allowed.withLock { $0 } == [nil, nil])
    permissions.endKelpQuestions(agent.id)

    let signing = Task { try await login() }
    #expect(try await waitFor { try asked() })
    #expect(!permissions.answerKelp(agent.id, question: nil, "allow", run: PasswordAsk.run("another question")))
    #expect(permissions.answerKelp(agent.id, question: nil, "allow", run: PasswordAsk.run(question)))
    #expect(try await signing.value == "signed in")
    #expect(allowed.withLock { $0 } == [nil, nil, nil, ask])

    // Nobody to ask: a command from outside Kelp's chats, or from an ssh host.
    let outside = #expect(throws: RPCError.self) { try relay.mayUsePasswords((nil, nil)) }
    #expect(outside?.message.contains("run in a chat of Kelp's") == true)
    let host = #expect(throws: RPCError.self) {
        try HostBrowser.$page.withValue(.object(["host": "box"])) { try relay.mayUsePasswords((agent.id, nil)) }
    }
    #expect(host?.message.contains("stay on this Mac") == true)
}

/// A login of the user's password manager takes a question at a time: to connect it, to open it, which login. Each
/// Allow sends the command again with what was allowed. The questions that need more than Allow get no Allow on the
/// row, and the row names no account the agent wasn't let use.
@Test func aPasswordManagersLoginIsAskedForStepByStep() async throws {
    let w = try await world(agents: [bot])
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let agent = try await w.c.call(SessionCreate(worktreeId: wt.id, agent: "bot"))
    let relay = BrowserRelay.of(w.d), permissions = w.d.sessions.permissions
    func ask(_ kind: PasswordAsk.Kind) -> JSONValue {
        var ask: [String: JSONValue] = [
            "kind": .string(kind.rawValue), "site": "shop.example", "origin": "https://shop.example"
        ]
        if kind != .pick { ask["manager"] = "Bitwarden" }   // of Kelp's own logins too, one may have to be picked
        return .object(ask)
    }
    let steps: [(kind: PasswordAsk.Kind, question: String)] = [
        (.offer, "Is your login for shop.example in Bitwarden?"),
        (.unlock, "Unlock Bitwarden to sign in to shop.example?"), (.pick, "Let agents sign in to shop.example?")
    ]
    // The app's window: each step wants the next one, and after the last the page is signed in.
    let asks = steps.map { ask($0.kind) }
    w.c.onEvent = { [c = w.c] event in
        guard let event = event as? UIBrowserEvent else { return }
        let done = event.args?["allowed"].flatMap(asks.firstIndex(of:)).map { $0 + 1 } ?? 0
        c.notify(
            UIBrowserReply(
                request: event.request, result: done < asks.count ? .object(["ask": asks[done]]) : "signed in"))
    }
    _ = try await w.c.call(UIPublish(state: ShownUI()))
    func login() async throws -> JSONValue {
        let call = UIBrowser(action: .login, args: .object([:]), worktreeId: wt.id)
        return try await Sessions.$asker.withValue(agent.id) { try await call.handle(relay, conn: 0) }
    }
    func answer(_ step: Int, _ answer: String) async throws {
        let question = steps[step].question
        #expect(
            try await waitFor {
                let waits = permissions.kelpWaits.withLock { $0[agent.id]?.count == 1 }
                return try waits && summary(w, agent.id) == question
            }, "\(question)")
        #expect(try w.d.store.session(agent.id)?.asksPermission == false, "\(question)")
        #expect(permissions.answerKelp(agent.id, question: nil, answer, run: PasswordAsk.run(question)))
    }

    // Not wanting to connect it is no answer about an account: the agent hears what it heard before there was an offer.
    let refused = Task { try await login() }
    try await answer(0, "deny")
    #expect(try await refused.value == .object(["site": "shop.example", "accounts": .array([])]))
    #expect(try await login()["accounts"] == .array([]))   // nor is it offered twice in a turn
    permissions.endKelpQuestions(agent.id)

    let signing = Task { try await login() }
    for step in steps.indices { try await answer(step, "allow") }
    #expect(try await signing.value == "signed in")

    let shut = Task { try await login() }
    try await answer(0, "allow")
    try await answer(1, "deny")
    let no = await #expect(throws: RPCError.self) { try await shut.value }
    #expect(no?.message == "The user didn't let you use their Bitwarden on shop.example: go on without it.")
}
