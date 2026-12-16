import Core
import Foundation

extension Main {
    /// Runs `client create|list|revoke`.
    static func clients(_ sub: String?, _ client: RPCClient) async throws {
        switch sub {
        case "create":
            let repoArgs = all("--repo")
            let capArgs = all("--cap")
            guard let name = args.first, !name.hasPrefix("-") else {
                fail("client create <name> --repo <id|name>... [--cap read,launch,send,ui-open]")
            }
            let repos = try await resolveClientRepos(repoArgs, client: client)
            let capabilities = parseClientCapabilities(capArgs)
            show(try await client.call(ClientCreate(name: name, repos: repos, capabilities: capabilities)))
        case "list":
            show(try await client.call(ClientList()))
        case "revoke":
            guard let prefix = args.first, !prefix.isEmpty else {
                fail("id required (see `kelp client list`)")
            }
            let grants = try await client.call(ClientList())
            let id = unique(prefix, among: grants.map(\.id), "client") { id in
                grants.first { $0.id == id }?.name ?? ""
            }
            show(try await client.call(ClientRevoke(id: id)))
        default:
            misuse("client", sub)
        }
    }

    /// Resolves `--repo <id|name>` arguments against known projects, or falls back to the current project when none are
    /// passed.
    private static func resolveClientRepos(_ given: [String], client: RPCClient) async throws -> [String] {
        guard !given.isEmpty else { return [try await currentRepoID(client)] }
        let repos = try await client.call(RepoList())
        return given.map { target in
            if let exact = repos.first(where: { $0.id == target }) { return exact.id }
            let named = repos.filter { $0.name.caseInsensitiveCompare(target) == .orderedSame }
            if named.count == 1 { return named[0].id }
            if named.count > 1 {
                notFound(
                    "“\(target)” is the name of more than one project",
                    named.map { "\($0.id.prefix(8))  \($0.name) (\($0.path))" })
            }
            return unique(target, among: repos.map(\.id), "project") { id in
                repos.first { $0.id == id }?.name ?? ""
            }
        }
    }

    /// Parses comma-separated or repeated `--cap` flags; defaults to least-privilege `[.read]`.
    private static func parseClientCapabilities(_ given: [String]) -> [ClientCapability] {
        let tokens = given.flatMap { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return [.read] }
        let valid = ClientCapability.allCases.map(\.rawValue).joined(separator: ", ")
        return tokens.map { raw in
            guard let capability = ClientCapability(rawValue: raw) else {
                fail("unknown capability “\(raw)” (use: \(valid))", code: 2)
            }
            return capability
        }
    }
}
