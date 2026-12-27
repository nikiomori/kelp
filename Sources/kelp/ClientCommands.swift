import Core
import Foundation

extension Main {
    /// Runs `client create|list|revoke`: the programs in the background that the user lets into projects.
    static func clients(_ sub: String?, _ client: RPCClient) async throws {
        switch sub {
        case "create":
            let approvals = has("--approvals"), given = all("--repo")
            guard args.count == 1, let name = args.first, !name.hasPrefix("-") else {
                fail("client create <name> [--repo <id|name>]… [--approvals]")
            }
            if approvals && given.isEmpty { fail("--approvals requires an explicit --repo <id|name>") }
            let repos = try await projects(given, client)
            let made = try await client.call(ClientCreate(name: name, repos: repos, approvals: approvals ? true : nil))
            if approvals && made.grant.approvals != true {
                _ = try await client.call(ClientRevoke(id: made.grant.id))
                fail("This Kelp service doesn't support --approvals. Update the service first.")
            }
            // On stderr, so `TOKEN=$(kelp client create …)` takes the token alone.
            FileHandle.standardError.write(Data("Token, shown once:\n".utf8))
            print(made.token)
        case "list": show(try await client.call(ClientList()))
        case "revoke":
            guard let prefix = args.first else { fail("id required (see `kelp client list`)") }
            let all = try await client.call(ClientList())
            let id = unique(prefix, among: all.map(\.id), "client") { id in all.first { $0.id == id }?.name ?? "" }
            _ = try await client.call(ClientRevoke(id: id))
        default: misuse("client", sub)
        }
    }

    /// The ids of the projects named by id or by name, or the project here when none is.
    private static func projects(_ given: [String], _ client: RPCClient) async throws -> [String] {
        guard !given.isEmpty else { return [try await currentRepoID(client)] }
        let repos = try await client.call(RepoList())
        return given.map { word in
            let named = repos.filter { $0.name.caseInsensitiveCompare(word) == .orderedSame }
            guard named.count < 2 else {
                notFound("\(word) is more than one project", named.map { "\($0.id.prefix(8))  \($0.path)" })
            }
            return named.first?.id
                ?? unique(word, among: repos.map(\.id), "project") { id in repos.first { $0.id == id }?.name ?? "" }
        }
    }
}
