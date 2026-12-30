import Core
import CryptoKit
import Foundation
import SystemConfiguration
import os

// MARK: - A call

extension PhoneBridge {
    /// The request that a phone sealed. `n` numbers the phone's own requests, and no number is used twice.
    struct Ask: Codable {
        var n: Double, method: String?, path: String?, body: JSONValue?
    }
    struct Reply: Codable, Equatable {
        var status: Int
        var body: JSONValue?
        static func failed(_ status: Int, _ error: String) -> Reply {
            Reply(status: status, body: .object(["error": .string(error)]))
        }
        /// A call that failed: 403 when the Mac refused it, 400 when it was asked wrong, 500 when something on the Mac
        /// went wrong. The phone shows the Mac's message either way.
        static func failed(_ error: Error) -> Reply {
            let rpc = error as? RPCError
            let status = rpc?.isRefusal == true ? 403 : rpc?.code == RPCError.invalidParams("").code ? 400 : 500
            return failed(status, error.rpcMessage)
        }
    }
    enum Admitted {
        /// The call is refused unopened, with 401 for a phone that is not paired or a box that doesn't open, and 409
        /// for a request number seen before.
        case refused(Int)
        case answer(String)
        case events(Stream)
        case ask(Ask, from: Asking, key: SymmetricKey)
    }
    /// Who sends a call: a paired phone, by its id, or someone who opened the link of a shared chat.
    enum Asking: Equatable {
        case phone(String)
        case reader(Share)
    }

    /// Checks a call's envelope: which phone sent it, that its box opens, and that it is new. It then handles pairing,
    /// unpairing and event streams, which need no agent, and passes any other call on as an `ask`.
    func admit(_ sent: Sent) -> Admitted {
        guard way != nil else { return .refused(503) }
        guard let id = sent.device, let box = sent.box else { return .refused(401) }
        if let share = shares[id] { return admit(box, reading: share, link: id) }
        var device: PhoneDevice
        let ask: Ask
        do {
            guard let known = devices[id] else { return try register(id, box: box) }
            device = known
            ask = try PhoneSeal.open(box, about: "q", key: device.key)
        } catch { return .refused(401) }
        guard device.admit(ask.n) else { return .refused(409) }
        if device.needsSaving {
            guard Log.session.attempt("keeping a phone's request number", { try save(device, id: id) }) != nil
            else { return .refused(503) }
        } else {
            devices[id] = device
        }
        let number = Int64(ask.n)
        switch (ask.method ?? "GET", ask.path) {
        case (_, "pair"): return .refused(401)
        case ("POST", "unpair"):
            guard
                let done = Self.sealed({ try PhoneSeal.seal(Reply(status: 204), about: "r\(number)", key: device.key) })
            else { return .refused(500) }
            guard Log.session.attempt("forgetting a phone", { try forget(id) }) != nil else { return .refused(503) }
            return .answer(done)
        case ("GET", "events"):
            return .events(Stream(device: id, key: device.key, number: number))
        default: return .ask(ask, from: .phone(id), key: device.key)
        }
    }

    private func register(_ id: String, box: String) throws -> Admitted {
        guard record?.devices[id] == nil, let pairing, pairing.until > Date(), id.wholeMatch(of: /[\w-]{16,32}/) != nil
        else { return .refused(401) }
        let ask: Ask = try PhoneSeal.open(box, about: "q", key: pairing.key)
        guard ask.method == "POST", ask.path == "pair",
            let mine = ask.body?["key"]?.string.flatMap(Data.init(base64URL:)), mine.count == 32,
            SymmetricKey(data: mine) != pairing.key
        else { return .refused(401) }
        let name = ask.body?["name"]?.string ?? "Phone"
        var device = PhoneDevice(key: SymmetricKey(data: mine), name: String(name.prefix(80)))
        guard device.admit(ask.n) else { return .refused(409) }
        let reply = Reply(status: 200, body: .object(["rekeyed": .bool(true)]))
        guard let answer = Self.sealed({ try PhoneSeal.seal(reply, about: "r\(Int64(ask.n))", key: pairing.key) })
        else { return .refused(500) }

        let account = "phone.device.\(id)"
        guard
            Log.session.attempt("keeping a phone's key", { try Keychain.set(mine.base64URL, account: account) }) != nil
        else { return .refused(503) }
        guard Log.session.attempt("keeping a paired phone", { try save(device, id: id) }) != nil else {
            Keychain.delete(account)
            return .refused(503)
        }
        self.pairing = nil
        // The Mac says which phone just paired, with Remove, in case it wasn't the user's.
        if let clients { clients.notify(PhonePairedEvent(phone: phone(id, device.kept)), to: clients.apps) }
        return .answer(answer)
    }

    func answer(_ ask: Ask, from asking: Asking) async -> Reply {
        switch asking {
        case .phone(let id): await answer(ask, from: id)
        case .reader(let share): await read(share, seen: ask.body?["seen"]?.string)
        }
    }

    /// Answers what is inside a phone's call. Each path maps to one of the daemon's methods, which is called as the
    /// user (`Asker`).
    func answer(_ ask: Ask, from device: String) async -> Reply {
        let method = ask.method ?? "GET", path = ask.path ?? "", sent = ask.body
        switch (method, path) {
        case ("GET", "agents"): return await agentList()
        case ("GET", "tabs"): return tabs()
        case ("POST", "tabs"): return openTab(sent)
        case ("POST", "overview"):
            // What the user typed for Agents Overview. kelpd refuses it while Settings › Agents keeps that off.
            guard let text = sent?["text"]?.string else { return .failed(400, "Send {\"text\"}.") }
            do {
                return Reply(
                    status: 200, body: .object(["id": .string(try await call(OverviewSend(text: text)).id)]))
            } catch { return .failed(error) }
        case ("GET", "push/key"):
            guard let key = vapid() else { return .failed(503, "The Mac's keychain is locked.") }
            return Reply(status: 200, body: .object(["key": .string(key.publicKey.x963Representation.base64URL)]))
        case ("POST", "push/subscribe"), ("DELETE", "push/subscribe"):
            let subscription = method == "POST" ? PushSubscription(sent) : nil
            if method == "POST", subscription == nil { return .failed(400, "Not a push subscription.") }
            guard var phone = devices[device] else { return .failed(401, "Phone is no longer paired.") }
            phone.push = subscription
            do { try save(phone, id: device) } catch { return .failed(503, "Couldn't save this notification setting.") }
            return Reply(status: 204)
        default: break
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 3, parts[0] == "projects", let project = parts[1].removingPercentEncoding {
            return await answer(method, project: project, parts[2], sent)
        }
        guard parts.count == 2 || parts.count == 3, parts[0] == "agents", let id = parts[1].removingPercentEncoding,
            parts.count == 2
                ? method == "GET"
                : (method == "GET" && Self.ofAgent.contains(parts[2]))
                    || (method == "POST" && Self.toAgent.contains(parts[2]))
        else { return .failed(404, "No such path.") }
        guard let session = session(id), PhoneAgent.shown(session) else { return .failed(404, "This agent is gone.") }
        guard asker != nil else { return .failed(503, "The Mac is not answering.") }
        do {
            switch parts.count == 3 ? parts[2] : "" {
            case "read":
                _ = try await call(SessionMarkRead(id: id))
                return Reply(status: 204)
            case "stop":
                // The agent stops what it is doing and waits. A message it took back is the user's to send again.
                guard let back = try await call(SessionStop(id: id, takes: true)) else { return Reply(status: 204) }
                return Reply(status: 200, body: .object(["text": .string(back)]))
            case "choose":
                let no = Reply(status: 200, body: .object(["ok": .bool(false)]))
                guard let answer = sent?["answer"]?.string, let question = sent?["question"]?.string,
                    !question.isEmpty
                else { return no }
                if let ask = session.follow?.ask, sent?["questionId"]?.string == ask {
                    return try await merge(session, answer, to: question) ?? no
                }
                // One of the question's own answers, by its label, as a click on Kelp's banner picks it.
                let isOwn = session.choices?.contains(answer) == true, questionId = sent?["questionId"]?.string
                // This Session only where the agent offers it.
                guard isOwn || questionId != nil && ["allow", "deny", "session"].contains(answer),
                    answer != "session" || session.allowsForSession != nil
                else { return no }
                let chose = SessionChoose(
                    id: id, answer: answer, question: question, questionId: questionId,
                    whole: isOwn ? sent?["whole"]?.string : nil)   // the command its card showed
                return Reply(status: 200, body: .object(["ok": .bool(try await call(chose))]))
            case "photo": return await photo(sent, from: device, to: session)
            case "reply":
                guard let text = sent?["text"]?.string else { return .failed(400, "Send {\"text\"}.") }
                try await say(text, to: session, at: sent?["questionId"]?.string)
                return Reply(status: 204)
            case "next": return try await next(sent, of: session)
            case "changes": return try await changes(sent, of: session)
            case "pull": return try await pull(of: session)
            case "screen": return try await screen(sent, of: session)
            case "key": return try await key(sent, to: session)
            case "rename": return try await rename(sent, session)
            case "translate": return try await translate(sent, session)
            case "unread":
                _ = try await call(SessionMarkUnread(id: id))
                return Reply(status: 204)
            case "close":
                _ = try await call(SessionKill(id: id))
                return Reply(status: 204)
            case "merge": return try await merge(sent, of: session)
            case "answer":
                guard case .object(let given)? = sent?["answers"] else { return .failed(400, "Send {\"answers\"}.") }
                let answers = given.mapValues { $0.array?.compactMap(\.string) ?? [] }
                return Reply(
                    status: 200,
                    body: .object(["ok": .bool(try await call(SessionAnswer(id: id, answers: answers)))]))
            default:
                var agent = agent(session)
                agent.merge(await conversationFields(of: session, seen: sent?["seen"]?.string)) { _, value in value }
                return Reply(status: 200, body: .object(agent))
            }
        } catch {
            return .failed(403, error.rpcMessage)   // The Mac refused, and the phone shows the Mac's message.
        }
    }
}

extension PhoneBridge {
    /// Answers whether a followed pull request goes in: Merge lands the commit the phone showed, and Not Now ends the
    /// following. nil when that isn't asked (any more).
    private func merge(_ session: Session, _ answer: String, to question: String) async throws -> Reply? {
        guard session.followAsks, let follow = session.follow, let workspace = session.worktreeId,
            follow.state == .ready, question == follow.question, ["allow", "deny"].contains(answer)
        else { return nil }
        if answer == "allow" {
            _ = try await call(
                GitHubPRMerge(worktreeId: workspace, pr: follow.number, method: "squash", head: follow.head))
        }
        _ = try await call(SessionFollow(id: session.id, on: false))
        return Reply(status: 200, body: .object(["ok": .bool(true)]))
    }

    /// A paired phone as Settings › Phone lists it: connected while it holds an event stream, and when it last called.
    func phone(_ id: String, _ kept: PhoneKept) -> PairedPhone {
        PairedPhone(
            id: id, name: kept.name, push: devices[id]?.push != nil,
            connected: streams.values.contains { $0.device == id },
            used: PhoneDevice.time(max(devices[id]?.last ?? 0, kept.last)))
    }
}

// MARK: - What the phone sends to an agent

extension PhoneBridge {
    /// What may be posted to `agents/<id>/`.
    static let toAgent: Set = [
        "choose", "answer", "reply", "next", "read", "stop", "photo", "merge", "key", "rename", "translate", "unread",
        "close"
    ]
    /// What may be read from `agents/<id>/`.
    static let ofAgent: Set = ["changes", "pull", "screen"]

    /// Sends what was typed. While the agent works it is held until the turn ends, as Kelp's own chat does, but not a
    /// slash command, nor for an agent whose turns Kelp can't read: it may never hear that the turn ended. While the
    /// agent asks `question`, the one the page showed, the words answer that, as in Kelp's chat: in a question with
    /// answers to pick they are the user's own, and to a permission they say No and come next. "": the page showed
    /// none, so words that meet one wait until it is answered. A page from before doesn't say which it showed.
    /// Limit: the page doesn't say what was pasted, so neither does this (`SessionSend.pasted`), and Claude Code tells
    /// its model of four lines or more that the user may not have written them. So it does of a chat's first message.
    private func say(_ text: String, to session: Session, at question: String?) async throws {
        let command = ClaudeCommands.parse(text) != nil && !text.contains("\n")   // a photo's path is none
        let asks = session.status == .waiting, showed = question == nil || question == session.questionId
        if !command, asks, showed {
            if let asked = session.oneQuestion {
                if try await call(SessionAnswer(id: session.id, answers: [asked: [text]])) { return }
            } else if session.asksPermission || session.asksWhole != nil, session.bot == nil {
                var no = SessionChoose("deny", to: session, whole: session.asksWhole)
                no.wordsFollow = true
                _ = try await call(no)
            }
        }
        // What is sent to a bot that asks is its answer.
        let waits = asks ? !showed && session.bot != nil : session.status == .working && !session.answeredAtWork
        if waits, !command, Session.readsTurns(of: session.agent) {
            _ = try await call(SessionNext(id: session.id, add: text))
        } else {
            _ = try await call(SessionSend(id: session.id, text: text))
        }
    }

    /// Takes back the held message `text`; with `now`, sends it at once. `ok` is false when it is held no more, or the
    /// agent asks something, which the message would answer.
    private func next(_ sent: JSONValue?, of session: Session) async throws -> Reply {
        guard let text = sent?["text"]?.string else { return .failed(400, "Send {\"text\"}.") }
        let now = sent?["now"]?.bool == true
        guard !(now && session.status == .waiting), try await call(SessionNext(id: session.id, take: text)) else {
            return Reply(status: 200, body: .object(["ok": .bool(false)]))
        }
        if now {
            do { _ = try await call(SessionSend(id: session.id, text: text)) } catch {
                _ = try await call(SessionNext(id: session.id, add: text))   // not taken: it is held again
                throw error
            }
        }
        return Reply(status: 200, body: .object(["ok": .bool(true)]))
    }

    /// The phone's list: the agents, the projects, what this Mac can do, and the limits.
    private func agentList() async -> Reply {
        refreshAgents()
        let agents = shown.values.sorted {
            ($0["statusAt"]?.string ?? "") > ($1["statusAt"]?.string ?? "")
        }
        var body: [String: JSONValue] = [
            "mac": .string(Self.macName), "agents": .array(agents.map(JSONValue.object)),
            "revision": .int(agentRevision),
            "stops": .bool(true),   // This Mac answers `agents/<id>/stop`, so the page shows Stop.
            "manages": .bool(true)   // It takes what a chat's menu sends, shows its terminal, and tells of a finish.
        ]
        // The version of the page that Kelp serves now. A phone that runs an older page (because Kelp updated
        // while the page stayed open) reloads.
        if server != nil, let page = PhoneHTTP.pageVersion { body["page"] = .string(page) }
        body["overview"] = .bool(settings[SettingKeys.overviewTalk] != "off")
        body.merge(await projectsAndKinds()) { _, new in new }
        body["limits"] = .array(await limits())
        body["tabs"] = .bool(keptTabs != nil)
        body["panels"] = .array(
            await panels().map { .object(["id": .string($0.id), "title": .string($0.title)]) })
        return Reply(status: 200, body: .object(body))
    }
}
