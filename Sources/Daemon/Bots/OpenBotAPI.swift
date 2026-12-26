import Agents
import Core
import Foundation

/// OpenBot's own door for programs on this Mac ("Local scripts"): it takes a message for a bot, says what the bot waits
/// for, and takes the answer. It is open on 127.0.0.1 while OpenBot runs and a bot allows it. Where it is and the token
/// that opens it are in files only the user can read, new at each start, so every call reads them again.
struct OpenBotAPI: Sendable {
    let root: URL, http: URLSession

    /// OpenBot doesn't run, or lets no program in.
    struct Closed: Error {}
    /// What OpenBot said instead of doing it, in its own words.
    struct Refusal: Error, CustomStringConvertible { let status: Int, description: String }

    /// A connection for this Mac only: no proxy, and nothing of the chats in a cache on disk.
    static func connection() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config)
    }

    private func file(_ name: String) -> String? {
        FileManager.default.contents(atPath: root.appendingPathComponent("automation/" + name).path)
            .map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    /// Where the door is, while the files say there is one. A crash leaves them there.
    var door: URL? {
        // Whatever the file says, the token goes nowhere but this Mac.
        file("url").flatMap(URL.init(string:)).flatMap { $0.scheme == "http" && $0.host == "127.0.0.1" ? $0 : nil }
    }

    /// Reads with no `body`, else posts it.
    private func call(
        _ path: String..., body: [String: JSONValue]? = nil, within seconds: TimeInterval = 10
    ) async throws -> JSONValue {
        guard let door, let token = file("token") else { throw Closed() }
        let url = path.reduce(door.appending(path: "v1/agents")) { $0.appending(component: $1) }
        var request = URLRequest(url: url, timeoutInterval: seconds)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let data: Data, response: URLResponse
        do { (data, response) = try await http.data(for: request) } catch let error as URLError
            where [.cannotConnectToHost, .networkConnectionLost].contains(error.code)
        { throw Closed() }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status != 401 else { throw Closed() }   // it started anew since the token was read
        guard (200..<300).contains(status) else {
            let said = Log.session.attempt("reading OpenBot's refusal") {
                try JSONDecoder().decode(JSONValue.self, from: data)["error"]?.string
            }
            throw Refusal(status: status, description: (said ?? nil) ?? "OpenBot answered \(status)")
        }
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }

    /// What `bot` waits for the user to say, first what holds it up.
    func asks(_ bot: Bot) async throws -> [BotAsk] { BotAsk.all(in: try await call(bot.id, "pending"), of: bot.name) }

    /// Sends `text` and returns the ids of its deliveries. The same `id` sent again is the same message.
    /// OpenBot answers once the bot's agent has started, which takes a while the first time.
    func send(_ text: String, id: String, to bot: String) async throws -> [String] {
        let sent = try await call(
            bot, "messages", body: ["text": .string(text), "clientMessageId": .string(id)], within: 60)
        return sent["deliveries"]?.array?.compactMap { $0["id"]?.string } ?? []
    }

    /// Answers a question: the labels picked, or the user's own words, by the id of each of its parts.
    func answer(_ answers: [String: [String]], to ask: String, of bot: String) async throws {
        let all = answers.mapValues { JSONValue.array($0.map(JSONValue.string)) }
        _ = try await call(bot, "prompts", ask, "answer", body: ["answers": .object(all)])
    }

    func allow(_ on: Bool, _ ask: String, of bot: String) async throws {
        _ = try await call(bot, "approvals", ask, "respond", body: ["decision": .string(on ? "accept" : "decline")])
    }

    func run(_ routine: String, of bot: String) async throws {
        _ = try await call(bot, "routines", routine, "run", body: [:])
    }

    /// Starts a new chat: the bot no longer has what was said before.
    func clear(_ bot: String) async throws { _ = try await call(bot, "context", "clear", body: [:]) }
}

/// What a bot waits for the user to say.
struct BotAsk: Sendable, Equatable {
    enum Kind: Sendable, Equatable {
        /// A question, with the id and the words of each of its parts.
        case question([Part])
        case permission
        /// Only OpenBot takes the answer: a secret, its browser taken over, or a permission whose words don't say it
        /// all here.
        case elsewhere
    }
    struct Part: Sendable, Equatable {
        var id: String, words: String, labels: [String]
    }
    let id: String
    var kind: Kind
    /// The ask as an agent's hook tells it (`Hooks.permissionAsk`, `Hooks.questions`).
    var notification: JSONValue
    /// The turn that runs waits for the answer. Without it, it's a question the bot went on without.
    var holds = true

    /// The same ask, for the user to answer in OpenBot.
    static func elsewhere(_ id: String, _ name: String) -> BotAsk {
        BotAsk(id: id, kind: .elsewhere, notification: .object(["message": .string("\(name) needs you in OpenBot")]))
    }

    /// The asks in OpenBot's answer to `pending`: those the bot's turn waits on, then questions it went on without.
    static func all(in pending: JSONValue, of name: String) -> [BotAsk] {
        let prompts = pending["prompts"]?.array ?? [], left = prompts.filter { $0["detached"]?.bool == true }
        let holding = prompts.filter { $0["detached"]?.bool != true }
        func questions(_ all: [JSONValue]) -> [BotAsk] { all.compactMap { question($0, of: name) } }
        return questions(holding) + (pending["approvals"]?.array ?? []).compactMap { permission($0, of: name) }
            + (pending["browserTakeovers"]?.array ?? []).compactMap { $0["requestId"]?.string }
            .map { elsewhere($0, name) }
            + questions(left).map { ask in
                var ask = ask
                ask.holds = false
                return ask
            }
    }

    private static func question(_ prompt: JSONValue, of name: String) -> BotAsk? {
        guard let id = prompt["requestId"]?.string else { return nil }
        let asked = prompt["questions"]?.array ?? []
        guard prompt["requiresOpenBot"]?.bool != true, !asked.isEmpty else { return elsewhere(id, name) }
        var parts: [Part] = [], shown: [JSONValue] = []
        for one in asked {
            guard let part = one["id"]?.string, var words = one["question"]?.string else { return elsewhere(id, name) }
            var options = one["options"]?.array, several = one["multiSelect"] ?? false
            // Choices to tick several of, or more than five, come as the last lines of the question's own words.
            if options == nil, part == "choice" {
                let lines = words.split(separator: "\n", omittingEmptySubsequences: false)
                let from = lines.lastIndex { !$0.hasPrefix("- ") }.map { $0 + 1 } ?? 0
                options = lines[from...].map { line in
                    let label = line.dropFirst(2), note = label.hasSuffix(")") ? label.range(of: " (") : nil
                    let about = note.map { label[$0.upperBound...].dropLast() } ?? ""
                    return .object([
                        "label": .string(String(note.map { label[..<$0.lowerBound] } ?? label)),
                        "description": .string(String(about))
                    ])
                }
                if from > 0, from < lines.count { words = lines[..<from].joined(separator: "\n") }
                several = true
            }
            words += one["detail"]?.string.map { "\n\n" + $0 } ?? ""
            let labels = (options ?? []).compactMap { $0["label"]?.string }
            parts.append(Part(id: part, words: words, labels: labels))
            shown.append(
                .object(["question": .string(words), "options": .array(options ?? []), "multiSelect": several]))
        }
        return BotAsk(
            id: id, kind: .question(parts), notification: hook("AskUserQuestion", ["questions": .array(shown)]))
    }

    private static func hook(_ tool: JSONValue, _ input: [String: JSONValue], cwd: JSONValue = .null) -> JSONValue {
        .object([
            "notification_type": "permission_request", "tool_name": tool, "tool_input": .object(input), "cwd": cwd
        ])
    }

    /// A permission gets Allow and Deny here only when its question says all of it: a command that is shown whole, or a
    /// change to files OpenBot knows the place of, with no other right asked for beside it.
    private static func permission(_ asked: JSONValue, of name: String) -> BotAsk? {
        guard let id = asked["requestId"]?.string else { return nil }
        let tool: (JSONValue, [String: JSONValue])? =
            switch asked["permissions"] ?? .null == .null ? asked["kind"]?.string : nil {
            case "command": asked["command"].map { ("Bash", ["command": $0]) }
            case "file-change": asked["grantRoot"].map { ("Edit", ["file_path": $0]) }
            default: nil
            }
        guard let tool else { return elsewhere(id, name) }
        let told = hook(tool.0, tool.1, cwd: asked["cwd"] ?? .null), question = Hooks.permissionAsk(told)
        // "Allow Bash?" says nothing of what would run: the place or the command came empty.
        guard Hooks.shownWhole(question), question != "Allow \(tool.0.string ?? "")?" else {
            return elsewhere(id, name)
        }
        return BotAsk(id: id, kind: .permission, notification: told)
    }

    /// The answer Kelp's card gave to a question (`SessionPermissionWait.encoded`: its words, and the answers to it in
    /// one line), as OpenBot takes it.
    func answers(_ given: String) -> [String: [String]]? {
        guard case .question(let parts) = kind,
            let all = Log.session.attempt(
                "reading an answer", { try JSONDecoder().decode([String: String].self, from: Data(given.utf8)) })
        else { return nil }
        var answers: [String: [String]] = [:]
        for part in parts {
            // One question comes back under the words its row shows, which are its first line.
            guard let text = all[part.words] ?? (parts.count == 1 ? all.values.first : nil) else { continue }
            answers[part.id] = part.picked(text)
        }
        return answers
    }
}

extension BotAsk.Part {
    /// The labels in `text`, which has them in their order with ", " between, or `text` itself: the user's own words.
    fileprivate func picked(_ text: String) -> [String] {
        var rest = Substring(text), found: [String] = []
        for label in labels where (rest + ", ").hasPrefix(label + ", ") {
            found.append(label)
            rest = rest.dropFirst(label.count + 2)
        }
        return rest.isEmpty && !found.isEmpty ? found : [text]
    }
}
