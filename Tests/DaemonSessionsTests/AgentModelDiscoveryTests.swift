import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

@Suite struct AgentModelDiscoveryTests {
    @Test func liveCatalogFormatsYieldLaunchSelectorsNotLabelsOrDiagnostics() {
        func models(_ source: AgentModelDiscovery, _ text: String) -> [String] {
            AgentsModels.choices(source.models(Data(text.utf8)))
        }
        #expect(models(.omp, #"{"models":[{"name":"Display","selector":"p/m"},{"selector":"p/m"}]}"#) == ["p/m"])
        #expect(models(.omp, "Unknown option --json").isEmpty)
        #expect(
            models(.codex, #"{"models":[{"slug":"live","visibility":"list"},{"slug":"old","visibility":"hide"}]}"#) == [
                "live"
            ])
        let initReply =
            #"{"response":{"request_id":"models","response":{"models":[{"value":"default"},{"value":"sonnet"}]}}}"#
        #expect(models(.claude, initReply) == ["sonnet"])
        #expect(models(.grok, "Default model: a\n\nAvailable models:\n  * a (default)\n    b\n") == ["a", "b"])
        #expect(models(.grok, "You are not logged in.").isEmpty)
        #expect(
            models(.pi, "provider model context max-out thinking images\np a 32k 8k no no\nq a 64k 4k yes yes") == [
                "p/a", "q/a"
            ])
        #expect(models(.opencode, "p/a\nq/a\nPlease run auth/login.") == ["p/a", "q/a"])
        #expect(models(.cursor, "Available models\na - A Display Name\nTip: use --model.") == ["a"])
        #expect(models(.antigravity, "Fetching available models...\na-high\tA (High)") == ["A (High)"])
        #expect(models(.kiro, #"[{"name":"example","rate_multiplier":1}]"#) == ["example"])
        #expect(models(.fx, #"{"models":[{"id":"my-server/model"}]}"#) == ["my-server/model"])
        #expect(models(.kimi, #"{"models":{"work":{"model":"wire-id"}}}"#) == ["work"])
        #expect(
            models(.gemini, #"{"model":{"name":"chosen"},"modelConfigs":{"customAliases":{"my-flash":{}}}}"#)
                == ["chosen", "my-flash"])
        let qwen = """
            {"security":{"auth":{"selectedType":"openai"}},"modelProviders":{
            "openai":[{"id":"chat"},{"id":"image","imageOnly":true}],"other":[{"id":"different-account"}]}}
            """
        #expect(models(.qwen, qwen) == ["chat"])
    }

    @Test func hermesUsesTheActiveProviderAndQualifiedConnectedAccounts() {
        let config = Data(#"{"provider":"a","default":"first"}"#.utf8)
        let cache = Data(
            #"{"a":{"models":["first","second"]},"b":{"models":["vendor/id"]},"stale":{"models":["old"]}}"#.utf8)
        let accounts = Data("b (1 credentials):\n  entry #1\n".utf8)
        #expect(
            AgentsModels.choices(AgentModelDiscovery.hermesModels(config: config, cache: cache, accounts: accounts))
                == ["first", "second", "b:vendor/id"])
        #expect(AgentModelDiscovery.hermesModels(config: config, cache: nil) == ["first"])
        #expect(AgentModelDiscovery.hermesModels(config: Data(), cache: cache).isEmpty)
    }

    @Test func installedManifestIsQueriedWithItsOwnEnvironmentOutsideTheCheckout() async throws {
        let command = tmp().appendingPathComponent("omp").path
        let script = """
            #!/bin/sh
            [ "$PWD" = / ] && [ "$*" = 'models --json --no-extensions' ] || exit 1
            printf '{"models":[{"selector":"%s/live"}]}' "$MODEL_PROVIDER"
            """
        try script.write(toFile: command, atomically: true, encoding: .utf8)
        chmod(command, 0o755)
        let agent = AgentManifest(
            id: "omp", name: "Configured", command: command, args: ["only-for-chat"],
            env: ["MODEL_PROVIDER": "connected"], modelFlag: "--model")
        let (d, c, _) = try daemon(agents: [agent])
        defer { d.stop() }
        #expect(try await c.call(AgentsModels(agent: "omp", worktreeId: nil)) == ["connected/live"])
        #expect(try await c.call(AgentsModels(agent: "not-installed", worktreeId: nil)).isEmpty)
    }

    /// OpenCode 2 says its models from a server of its own, which ends with the answer. Version 1 has no such option.
    @Test(arguments: [("opencode v2.6.7", ["p/own"]), ("1.17.11", ["p/listed"])])
    func openCodesListLeavesNoServerRunning(version: String, models: [String]) async throws {
        let folder = tmp().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let command = folder.appendingPathComponent("opencode").path
        let script = """
            #!/bin/sh
            case "$*" in
            --version) echo '\(version)' ;;
            'models --standalone') [ '\(version)' != 1.17.11 ] && echo p/own ;;
            models) echo p/listed ;;
            esac
            """
        try script.write(toFile: command, atomically: true, encoding: .utf8)
        chmod(command, 0o755)
        let agent = AgentManifest(id: "opencode", name: "OpenCode", command: command, modelFlag: "-m")
        let (d, c, _) = try daemon(agents: [agent])
        defer { d.stop() }
        #expect(try await c.call(AgentsModels(agent: "opencode", worktreeId: nil)) == models)
    }
}
