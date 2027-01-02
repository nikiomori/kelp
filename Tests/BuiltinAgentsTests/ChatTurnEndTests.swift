import AppKit
import Core
import Foundation
import SwiftUI
import TestSupport
import Testing
import os

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// The end of a turn on the page, which the agent's status and its file tell of, one after the other.

private typealias Turn = SessionConversation.Turn

/// One turn for each letter: a message, what tools did, an answer, A one the file says ended the turn, x work the user
/// stopped, h an answer the user stopped, k what the daemon kept of that.
private func turns(_ kinds: String) -> [Turn] {
    kinds.enumerated().map { place, kind in
        let at = Date(timeIntervalSince1970: Double(place) * 10)
        var turn = Turn(
            id: (kind == "k" ? "stopped-" : "") + "\(kind.lowercased())\(place + 1)",
            role: kind == "u" ? .user : "aAhk".contains(kind) ? .agent : .did,
            text: "It is done.", at: at)
        turn.ended = at.addingTimeInterval(5)
        turn.over = ["A": true, "x": false, "h": false, "k": false][kind]
        return turn
    }
}

/// What the page has under its words after each step: the answers with their line, then what the agent does or the room
/// for it. A step is the status, with what was read ("" for nothing new) after it, or a message sent.
@Test(
    arguments: [
        // The status is there first, then the file has the words that were seen as they came.
        "ua:a2, sent:a2 room, working:a2 work, uau:a2 work, says:a2 work, done:a2 work, uaua:a2 a4",
        // The file is first, and may say that the turn is over.
        "uA:a2, sent:a2 room, working:a2 work, uAu:a2 work, uAuA:a2 work, done:a2 work, uAuA:a2 a4",
        // Its words come late, without having been seen.
        "u:room, working:work, ud:work, done:work, ud:work, uda:a3",
        // It says nothing, or was stopped at work.
        "u:room, working:work, ud:work, done:work, later:work, ud:",
        "u:room, working:work, ud:work, done:work, ux:",
        // Stopped as it answered, its file has more words than were seen, or never any.
        "working:work, u:work, idle:work, uk:work, uh:h2", "working:work, u:work, idle:work, later:work, uk:stopped-k2",
        // It has answered, and what it started still runs and wakes it.
        "u:room, working:work, uA:work, answered:work, uA:a2 work, working:a2 work, uAd:a2 work",
        // The first message waits as the agent starts, which may ask something before that. Its file or its status is
        // first then.
        "wait:work, asks:, idle:work, wait:work, u:work, working:work, ud:work, uda:work, done:work, uda:a3",
        "wait:work, working:work, u:work, error:room", "wait:work, exited:room",
        // An error ended it, or it asks before it goes on.
        "ua:a2, working:a2 work, uaud:a2 work, error:a2", "ua:a2, working:a2 work, uaud:a2 work, asks:a2"
    ])
@MainActor func aTurnEndsOnThePageInOneStep(steps: String) {
    let app = BareApp().app, model = ChatModel(id: "a", app: app)
    app.sessions = [Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude", status: .idle)]
    for step in steps.components(separatedBy: ", ") {
        let (what, shown) = (step.prefix { $0 != ":" }, step.drop { $0 != ":" }.dropFirst())
        switch what {
        case "sent": model.sending = ["It is done."]
        case "says": app.land(ConversationEvent(session: "a", version: "1", saying: "It is done."))
        case "working": (app.sessions[0].status, app.sessions[0].answered) = (.working, nil)
        case "answered": app.sessions[0].answered = true
        case "later": app.sessions[0].statusAt = Date(timeIntervalSinceNow: -2)
        case "asks": (app.sessions[0].status, app.sessions[0].choices) = (.waiting, ["Yes", "No"])
        case "done", "error", "idle", "exited": app.sessions[0].status = AgentStatus(rawValue: String(what))!
        case "wait":
            var read = SessionConversation.Conversation(turns: [], more: false, known: false)
            read.waiting = ["It is done."]
            model.show(read)
        default: model.show(.init(turns: turns(String(what)), more: false, known: true))
        }
        let row = model.showsWork ? ["work"] : model.startsSoon ? ["room"] : []
        #expect((model.answers.keys.sorted() + row).joined(separator: " ") == shown, "\(what) in \(steps)")
    }
}

/// Until the turn's end is on the page the line doesn't say that the agent is done.
@Test @MainActor func theLineSaysWorkingToTheEnd() {
    let app = BareApp().app, model = ChatModel(id: "a", app: app)
    app.sessions = [Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude", status: .working)]
    model.show(.init(turns: turns("u"), more: false, known: true))
    let words = ChatLive(model: model).words
    app.sessions[0].status = .done
    #expect(model.showsWork && ChatLive(model: model).words == words && words == AgentStatus.working.words)
}

extension OneAtATime {
    /// The conversation is read as the agent is through, though nothing said that it changed. What it writes after that
    /// is waited for.
    @Test func theEndOfATurnIsRead() async throws {
        _ = testHome
        let path = tmp().path + "/kelp-end-\(getpid()).sock", server = try Unix.listen(path)
        defer {
            close(server)
            unlink(path)
        }
        let answers = try ["u", "ud", "uda"].map {
            let read = SessionConversation.Conversation(turns: turns($0), more: false, known: true)
            return String(decoding: try JSONEncoder().encode(read), as: UTF8.self)
        }
        let asked = OSAllocatedUnfairLock(initialState: 0)
        Thread.detachNewThread {   // until the app's client hangs up (the test's end)
            let fd = accept(server, nil, nil)
            defer { close(fd) }
            var lines = LineBuffer(), buf = [UInt8](repeating: 0, count: 65536)
            while case let n = read(fd, &buf, buf.count), n > 0 {
                for line in lines.append(Data(buf[0..<n])) {
                    guard let m = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                        let id = m["id"] as? Int, m["method"] as? String == SessionConversation.name
                    else { continue }
                    let count = asked.withLock { count in
                        count += 1
                        return count
                    }
                    let answer = answers[min(count, answers.count) - 1]
                    _ = Unix.writeAll(fd, Data((#"{"jsonrpc":"2.0","id":\#(id),"result":\#(answer)}"# + "\n").utf8))
                }
            }
        }
        let app = AppModel(builtins: []), client = try RPCClient(socket: path), model = ChatModel(id: "a", app: app)
        defer { client.close() }
        app.daemon.use(client)
        app.sessions = [
            Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude", status: .working)
        ]
        let view = NSHostingView(
            rootView: ChatView(model: model, watched: Watched(.conversation, in: app), field: ChatField.Handle()))
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 500, height: 400), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        #expect(try await waitFor(20) { model.turns.count == 1 })
        app.sessions[0].status = .done
        #expect(try await waitFor(20) { model.turns.count == 2 })
        app.land(ConversationEvent(session: "a", version: "2"))
        #expect(try await waitFor(20) { model.answers["a3"] != nil && !model.showsWork })
        #expect(asked.withLock { $0 } == 3)
    }

    /// Where it can't be read any more, the agent isn't shown at work for longer than a moment.
    @Test func anEndThatCantBeReadIsWaitedForAMoment() async {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)   // no daemon
        app.sessions = [
            Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude", status: .working)
        ]
        model.show(.init(turns: turns("ud"), more: false, known: true))
        app.sessions[0].status = .done
        #expect(model.showsWork)
        await model.follow()
        #expect(!model.showsWork)
    }
}
