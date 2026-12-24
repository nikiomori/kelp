import Agents
import Core
import Foundation
import os

/// A CLI may return diagnostics instead of a catalog. Keep the default model usable and keep account data out of logs.
private func catalogJSON<T: Decodable>(_ data: Data, as type: T.Type = JSONValue.self) -> T? {
    do { return try JSONDecoder().decode(type, from: data) } catch {
        Log.session.debug("Could not decode model catalog as \(String(describing: type), privacy: .public)")
        return nil
    }
}

extension AgentsModels: Handled {
    func handle(_ setup: SessionSetup) throws -> [String] {
        guard let manifest = setup.agent(agent), manifest.modelFlag != nil,
            let source = AgentModelDiscovery(rawValue: agent),
            let preset = AgentManifest.presets.first(where: { $0.id == agent }),
            preset.command == (manifest.command as NSString).lastPathComponent,
            let exe = LoginPath.find(manifest.command)
        else { return [] }
        let profile = setup.profiles.of(worktree: worktreeId)
        // Never open a checkout, feed a prompt, or run hooks simply because a picker opened. In particular, don't
        // carry manifest.args here: they are for launching a conversation, not listing models.
        let env = setup.askingEnv(manifest, profile: profile, account: setup.profiles.account(profile, agent: agent))
        func read(_ args: [String], input: String? = nil) -> Data? {
            AgentModelDiscovery.ask(exe, args, input: input, cwd: "/", env: env)
        }
        // Kiro can start device-code login on --list-models. Don't call it without an existing login.
        if source == .kiro, read(["whoami"]) == nil { return [] }
        guard let args = source.args else {
            guard let home = AgentHome.dir(agent, env: env),
                let settings = Data(head: 4 << 20, of: home.appendingPathComponent("settings.json"))
            else { return [] }
            return Self.choices(source.models(settings))
        }
        guard let data = read(args, input: source.input) else { return [] }
        if source == .hermes {
            // `hermes model` is an interactive *settings editor*. Read the authenticated picker cache next to this
            // profile's config instead. `config path` follows a sticky profile as well as HERMES_HOME.
            let path = read(["config", "path"]).map {
                String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let cache = path.flatMap { path -> Data? in
                guard path.hasPrefix("/"), (path as NSString).lastPathComponent == "config.yaml" else { return nil }
                let url = URL(fileURLWithPath: path).deletingLastPathComponent()
                    .appendingPathComponent("provider_models_cache.json")
                return Data(head: 4 << 20, of: url)
            }
            let accounts = cache == nil ? nil : read(["auth", "list"])
            return Self.choices(AgentModelDiscovery.hermesModels(config: data, cache: cache, accounts: accounts))
        }
        return Self.choices(source.models(data))
    }

    /// Keep the CLI's order and spelling, not duplicates, empty strings or terminal control sequences.
    static func choices(_ models: [String]) -> [String] {
        var seen = Set<String>()
        return models.compactMap { raw in
            let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !id.hasPrefix("-"), id.rangeOfCharacter(from: .controlCharacters) == nil,
                seen.insert(id).inserted
            else { return nil }
            return id
        }
    }
}

extension SessionSetup {
    /// The environment a question to an agent's own CLI runs in: `profile`'s, with the agent's login of
    /// `account`.
    func askingEnv(_ manifest: AgentManifest, profile: String?, account: String?) -> [String: String] {
        var overrides = manifest.resolvedEnv.merging(profiles.env(profile)) { $1 }
        if let account, let home = self.profile(account, agent: manifest.id) {
            overrides[home.key] = home.dir
        }
        var env = PTY.environment(ProcessInfo.processInfo.environment, overrides)
        env["PATH"] = Sessions.childPath
        env["NO_COLOR"] = "1"
        return env
    }
}

extension SessionOffers: Handled {
    /// Claude Code lists its models and commands in answer to one request, and starts no turn. It is asked in the
    /// chat's own folder, whose commands and skills it lists too, and with its hooks off.
    func handle(_ addons: AgentAddons) throws -> Offers {
        guard let session = addons.live[id]?.snapshot, session.agent == Session.claudeAgent, session.tmux == nil,
            let manifest = addons.setup.agent(session.agent),
            let exe = LoginPath.find(manifest.command), let args = AgentModelDiscovery.claude.args
        else { return Offers() }
        let env = addons.setup.askingEnv(manifest, profile: session.kelpProfile, account: session.profile)
        let reply = AgentModelDiscovery.ask(
            exe, args, input: AgentModelDiscovery.claude.input, cwd: session.cwd, env: env)
        return reply.map(Self.claude) ?? Offers()
    }

    /// Reads Claude Code's answer. Its older models ("overflow") and those with a bigger window aren't rows of its
    /// model screen that a name alone finds, so they're left out.
    static func claude(_ data: Data) -> Offers {
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            guard let answer = catalogJSON(Data(line.utf8))?["response"]?["response"],
                let models = answer["models"]?.array
            else { continue }
            var offers = Offers()
            offers.models = models.compactMap { model in
                guard let id = model["value"]?.string, id != "default", !id.contains("["),
                    model["overflow"]?.bool != true
                else { return nil }
                return Model(
                    id: id, name: model["displayName"]?.string ?? id,
                    efforts: model["supportedEffortLevels"]?.array?.compactMap(\.string) ?? [])
            }
            let auto = models.contains { $0["supportsAutoMode"]?.bool == true }
            offers.modes = [.manual, .acceptEdits, .plan] + (auto ? [.auto] : [])
            offers.commands = (answer["commands"]?.array ?? []).compactMap { command in
                guard let name = command["name"]?.string, !name.hasPrefix("_") else { return nil }
                let about = command["description"]?.string ?? ""
                return Command(
                    name: name, about: String(about.split(whereSeparator: \.isNewline).first ?? ""),
                    skill: command["builtin"]?.bool != true,
                    hint: command["argumentHint"]?.string.flatMap { $0.isEmpty ? nil : $0 },
                    aliases: command["aliases"]?.array?.compactMap(\.string))
            }
            return offers
        }
        return Offers()
    }
}

extension SessionTune: AsyncHandled {
    static let agents = AgentAccess.none   // the user's own choice; an agent's chat is its user's to set
    func handle(_ table: SessionTable) async throws -> Bool {
        guard let live = table[id], live.snapshot.agent == Session.claudeAgent, live.snapshot.tmux == nil
        else { return false }
        return try await live.tune(self)
    }
}

/// Only noninteractive, read-only commands. An unknown agent has its manifest's choices and its own default.
enum AgentModelDiscovery: String {
    case omp, hermes, grok, pi, opencode, kilo, cursor, antigravity, codex, claude, copilot, fx, auggie, kiro
    case gemini, qwen, kimi

    var args: [String]? {
        switch self {
        case .omp: ["models", "--json", "--no-extensions"]
        case .hermes: ["config", "get", "model", "--json"]
        case .grok, .opencode, .kilo, .antigravity: ["models"]
        case .pi: ["--no-extensions", "--list-models"]
        case .cursor: ["--list-models"]
        case .codex: ["debug", "models"]
        case .claude:
            [
                "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                "--no-session-persistence", "--strict-mcp-config", "--settings", #"{"disableAllHooks":true}"#
            ]
        case .copilot: ["config", "model"]
        case .fx: ["models", "--json"]
        case .auggie: ["model", "list", "--json"]
        case .kiro: ["chat", "--list-models", "--format", "json"]
        case .gemini, .qwen: nil   // settings.json in the agent's account home
        case .kimi: ["provider", "list", "--json"]
        }
    }

    /// Runs an agent's CLI for its answer. nil when it failed or took too long.
    static func ask(_ exe: String, _ args: [String], input: String?, cwd: String, env: [String: String]) -> Data? {
        do {
            let reply = try Subprocess.run(
                [exe] + args, cwd: cwd, env: env, stdin: input.map { Data($0.utf8) }, timeLimit: 8, limit: 4 << 20)
            guard reply.status == 0, !reply.timedOut, !reply.truncated else { return nil }
            return reply.stdout
        } catch {
            Log.session.debug("Could not ask \((exe as NSString).lastPathComponent, privacy: .public): \(error)")
            return nil
        }
    }

    var input: String? {
        guard self == .claude else { return nil }
        return #"{"type":"control_request","request_id":"models","request":{"subtype":"initialize"}}"# + "\n"
    }

    func models(_ data: Data) -> [String] {
        func lines() -> [Substring] { String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) }
        switch self {
        case .omp:
            return catalogJSON(data)?["models"]?.array?.compactMap { $0["selector"]?.string } ?? []
        case .codex:
            struct Catalog: Decodable {
                struct Model: Decodable { let slug: String, visibility: String }
                let models: [Model]
            }
            return catalogJSON(data, as: Catalog.self)?.models.compactMap {
                $0.visibility == "list" ? $0.slug : nil
            } ?? []
        case .claude:
            for line in lines() {
                guard let result = catalogJSON(Data(line.utf8))?["response"], result["request_id"]?.string == "models",
                    let models = result["response"]?["models"]?.array
                else { continue }
                return models.compactMap { $0["value"]?.string }.filter { $0 != "default" }
            }
            return []
        case .grok:
            let models = lines().drop(while: { $0.trimmingCharacters(in: .whitespaces) != "Available models:" })
            return models.dropFirst().compactMap { line in
                guard line.first?.isWhitespace == true else { return nil }
                let words = line.split(whereSeparator: \.isWhitespace).drop(while: { $0 == "*" || $0 == "-" })
                guard let id = words.first, words.dropFirst().allSatisfy({ $0 == "(default)" }) else { return nil }
                return String(id)
            }
        case .pi:
            return lines().compactMap { line in
                let fields = line.split(whereSeparator: \.isWhitespace)
                guard fields.count == 6, ["yes", "no"].contains(fields[4]), ["yes", "no"].contains(fields[5])
                else { return nil }
                return "\(fields[0])/\(fields[1])"
            }
        case .opencode, .kilo:
            return lines().compactMap { $0.wholeMatch(of: /[\w.-]+\/[^\s]+/).map { String($0.output) } }
        case .cursor:
            // Cursor prints `id - Display Name` rows between its header and its hint for --model.
            return lines().compactMap { $0.firstMatch(of: /^\s*([\w.-]+)\s-\s/).map { String($0.1) } }
        case .antigravity:
            return lines().compactMap { line in
                let fields = line.split(separator: "\t", maxSplits: 1)
                // --model accepts the label, including its effort suffix, as one argument.
                return fields.count == 2 && fields[0] != "ID" ? String(fields[1]) : nil
            }
        case .fx, .auggie, .kiro:
            let catalog = catalogJSON(data)
            return (catalog?["models"]?.array ?? catalog?.array ?? []).compactMap {
                self == .kiro ? $0["name"]?.string : ($0["id"]?.string ?? $0.string)
            }
        case .copilot:
            let result = lines()
            return result.count == 1 ? [String(result[0])] : []
        case .kimi:
            guard case .object(let models)? = catalogJSON(data)?["models"] else { return [] }
            return models.keys.sorted()   // --model takes the configured alias, not the name the provider uses
        case .gemini, .qwen:
            let settings = catalogJSON(data)
            var result = settings?["model"]?["name"]?.string.map { [$0] } ?? []
            if self == .gemini, case .object(let aliases)? = settings?["modelConfigs"]?["customAliases"] {
                result += aliases.keys.sorted()
            } else if let provider = settings?["security"]?["auth"]?["selectedType"]?.string,
                let rows = settings?["modelProviders"]?[provider]?.array
            {
                result += rows.compactMap { $0["imageOnly"]?.bool == true ? nil : $0["id"]?.string }
            }
            return result
        case .hermes: return Self.hermesModels(config: data, cache: nil)
        }
    }

    static func hermesModels(config: Data, cache: Data?, accounts: Data? = nil) -> [String] {
        guard let config = catalogJSON(config) else { return [] }
        let provider = config["provider"]?.string, selected = config["default"]?.string ?? config.string
        var models = selected.map { [$0] } ?? []
        guard let cache, let catalog = catalogJSON(cache) else { return models }
        if let provider, let rows = catalog[provider]?["models"]?.array { models += rows.compactMap(\.string) }
        // Cached rows can survive logout. Only other providers Hermes still has a credential for are offered.
        // Their qualified startup selector is provider:model (which also works for model IDs containing `/`).
        if let accounts {
            for line in String(decoding: accounts, as: UTF8.self).split(whereSeparator: \.isNewline) {
                guard let match = line.wholeMatch(of: /([\w.-]+) \([1-9][0-9]* credentials?\):/),
                    String(match.1) != provider, let rows = catalog[String(match.1)]?["models"]?.array
                else { continue }
                models += rows.compactMap { $0.string.map { "\(match.1):\($0)" } }
            }
        }
        return models
    }
}
