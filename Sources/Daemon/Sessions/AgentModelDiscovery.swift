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
        var overrides = manifest.resolvedEnv.merging(setup.profiles.env(profile)) { $1 }
        if let account = setup.profiles.account(profile, agent: agent),
            let home = setup.profile(account, agent: agent)
        {
            overrides[home.key] = home.dir
        }
        var env = PTY.environment(ProcessInfo.processInfo.environment, overrides)
        env["PATH"] = Sessions.childPath
        env["NO_COLOR"] = "1"
        // Never open a checkout, feed a prompt, or run hooks simply because a picker opened. In particular, don't
        // carry manifest.args here: they are for launching a conversation, not listing models.
        func read(_ args: [String], input: String? = nil) -> Data? {
            do {
                let reply = try Subprocess.run(
                    [exe] + args, cwd: "/", env: env, stdin: input.map { Data($0.utf8) },
                    timeLimit: 8, limit: 4 << 20)
                guard reply.status == 0, !reply.timedOut, !reply.truncated else { return nil }
                return reply.stdout
            } catch {
                Log.session.debug("Could not run model discovery for \(agent): \(error)")
                return nil
            }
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
