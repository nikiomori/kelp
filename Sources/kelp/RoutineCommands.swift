import Core
import Foundation

extension Main {
    /// Runs `routine add|list|run|rm`.
    static func routines(_ sub: String?, _ client: RPCClient) async throws {
        func id() async throws -> String {
            guard let prefix = args.first, !prefix.isEmpty else { fail("id required (see `kelp routine list`)") }
            let all = try await client.call(RoutineList()).routines
            return unique(prefix, among: all.map(\.id), "routine") { id in all.first { $0.id == id }?.name ?? "" }
        }
        switch sub {
        case "add":
            let prompt = flag("--prompt"), agent = flag("--agent") ?? Session.claudeAgent, model = flag("--model")
            let every = Routine.Every(rawValue: flag("--every") ?? "weekdays")
            let at = flag("--at") ?? (every == .hourly ? ":00" : "9:00"), day = flag("--day") ?? "mon",
                skip = has("--skip-missed"), onlyIf = flag("--only-if"), once = flag("--once")
            // A word that isn't a time or a schedule is refused rather than taken for midnight or weekdays, and so is
            // --help.
            let parts = at.split(separator: ":", omittingEmptySubsequences: false),
                hm = parts.compactMap { $0.isEmpty ? 0 : Int($0) }
            let days = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
            guard let prompt, let every, let name = args.first, !name.hasPrefix("-"), hm.count == parts.count,
                let weekday = days.firstIndex(of: String(day.lowercased().prefix(3)))
            else {
                fail(
                    "routine add <name> --prompt <text> [--every hourly|daily|weekdays|weekly] [--at 9:00] [--day mon] "
                        + "[--only-if <command>]")
            }
            let time = hm.count > 1 ? hm[0] * 60 + hm[1] : hm[0] * 60
            let onceAt = once.map { words in
                guard let date = moment(words) else { fail("--once takes a date and a time: \"2027-01-04 9:00\"") }
                return date
            }
            // Agents Overview's agent is in no project, and what it plans is about all of them unless it names one.
            let inOverview = Paths.real(FileManager.default.currentDirectoryPath) == Paths.real(Paths.overview.path)
            let repo = try await inOverview ? flag("--repo") ?? "" : currentRepoID(client)
            show(
                try await client.call(
                    RoutineSet(
                        routine: Routine(
                            name: name, repoId: repo, agent: agent, model: model,
                            prompt: prompt,
                            every: every, time: time, weekday: weekday + 1, onWake: !skip, onlyIf: onlyIf,
                            once: onceAt))))
        case "list": show(try await client.call(RoutineList()))
        case "run": show(try await client.call(RoutineRun(id: try await id())))
        case "rm": _ = try await client.call(RoutineDelete(id: try await id()))
        default: misuse("routine", sub)
        }
    }

    /// "2027-01-04 9:00" on this Mac's clock; nil for anything else.
    private static func moment(_ words: String) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd H:mm"
        return format.date(from: words)
    }
}
