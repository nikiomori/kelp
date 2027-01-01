import AgentData
import Core
import CoreUsage
import Foundation

/// OpenCode has no plan limit to show, so its row says what it spent, from its own `opencode stats` (no credentials
/// read). OpenRouter's free models allow so many requests a UTC day to one account, whichever agent sends them: they
/// are counted from OpenCode's stats and from pi's and oh-my-pi's sessions.
extension AgentUsage {
    struct OpenCodeState {
        var spend: UsageGet.Spend?
        /// OpenRouter's free requests since the UTC day began.
        var openRouter = 0
        /// Whether OpenRouter's free models were used in the last 14 days, which keeps its row at "0 of 50".
        var openRouterLately = false
        var at = Date.distantPast, readAt: Date?
        var running = false
    }

    /// The agents that can send OpenRouter's free requests and leave a count of them Kelp can read.
    static let openRouterAgents = ["opencode", "pi", "omp"]
    static let openCodeEvery: TimeInterval = 600

    /// One `opencode stats` span: what it cost, its requests (steps), the free ones by provider, and those to
    /// OpenRouter's free models.
    struct OpenCodeStats: Equatable {
        var cost: Double, requests: Int, free: [UsageGet.Spend.Free], openRouterFree: Int
    }

    /// The providers whose models cost nothing when they're free ones, by OpenCode's id. A model that costs nothing on
    /// another provider (a coding plan, a local model) isn't a free model.
    private static let freeProviders = ["opencode": "OpenCode Zen", "openrouter": "OpenRouter"]

    /// Whether a model is one of OpenRouter's free ones: its id ends in ":free", or it is the router that picks one.
    static func openRouterFree(_ model: String) -> Bool {
        model.hasSuffix(":free") || model.hasSuffix("openrouter/free")
    }

    /// Reads `opencode stats --cost --models --json`.
    static func parseOpenCodeStats(_ printed: String) -> OpenCodeStats? {
        guard let start = printed.firstIndex(of: "{"), let end = printed.lastIndex(of: "}"),
            let object = Log.session.attempt(
                "reading OpenCode's stats",
                {
                    try JSONSerialization.jsonObject(with: Data(printed[start...end].utf8))
                }) as? [String: Any]
        else { return nil }
        let models = object["models"] as? [[String: Any]] ?? []
        var free: [String: Int] = [:], openRouter = 0
        for entry in models {
            let model = entry["model"] as? [String: Any], provider = model?["providerID"] as? String ?? ""
            let id = model?["id"] as? String ?? "", steps = (entry["steps"] as? NSNumber)?.intValue ?? 0
            guard (entry["cost"] as? NSNumber)?.doubleValue ?? 0 == 0, let name = freeProviders[provider] else {
                continue
            }
            free[name, default: 0] += steps
            if provider == "openrouter", openRouterFree(id) { openRouter += steps }
        }
        return OpenCodeStats(
            cost: (object["cost"] as? NSNumber)?.doubleValue ?? 0,
            requests: (object["steps"] as? NSNumber)?.intValue ?? 0,
            free: free.map { UsageGet.Spend.Free(provider: $0.key, requests: $0.value) }
                .sorted { ($0.requests, $1.provider) > ($1.requests, $0.provider) },
            openRouterFree: openRouter)
    }

    /// Reads OpenCode's spend and counts OpenRouter's free requests, every 10 minutes while one of the agents that send
    /// them was used lately.
    func refreshOpenCodeIfStale(now: Date = Date()) {
        guard readsPlans else { return }
        let used = usedLately().intersection(Self.openRouterAgents)
        guard !used.isEmpty else { return }
        let start = openCode.withLock { state -> Bool in
            guard !state.running, now.timeIntervalSince(state.at) > Self.openCodeEvery else { return false }
            state.running = true
            state.at = now
            return true
        }
        guard start else { return }
        DispatchQueue.global(qos: .utility).async { [self] in
            var month: OpenCodeStats?, today: OpenCodeStats?
            if used.contains("opencode"), let path = LoginPath.find("opencode") {
                // `--days N` is the last N days with today, so the day of the month is the month so far. A private
                // server for the run, which leaves no OpenCode service running after it.
                let stats = { (days: Int) in
                    Subprocess.printed(
                        [path, "stats", "--standalone", "--cost", "--models", "--json", "--days", "\(days)"],
                        path: LoginPath.value, timeout: 30
                    ).flatMap(Self.parseOpenCodeStats)
                }
                month = stats(Calendar.current.component(.day, from: now))
                today = stats(0)
            }
            // Limit: OpenCode counts its day from local midnight, OpenRouter from UTC midnight.
            var count = today?.openRouterFree ?? 0, lately = (month?.openRouterFree ?? 0) > 0
            for format in [UsageFormat.pi, .omp] where used.contains(format.rawValue) {
                guard let root = format.defaultRoot, let index = agentIndexes[format],
                    FileManager.default.fileExists(atPath: root.path)
                else { continue }
                count += index.calls(roots: [root], since: Self.utcDay(now), matching: Self.openRouterFree)
                lately =
                    lately
                    || index.rows(roots: [root], since: now - Self.probeLately).contains {
                        Self.openRouterFree($0.model)
                    }
            }
            let spend = month.map { month in
                UsageGet.Spend(
                    month: month.cost, today: today?.cost ?? 0, requests: month.requests,
                    requestsToday: today?.requests ?? 0, free: month.free)
            }
            openCode.withLock { [count, lately] in
                $0.spend = spend
                $0.openRouter = count
                $0.openRouterLately = lately || count > 0
                $0.readAt = Date()
                $0.running = false
            }
        }
    }

    /// When the UTC day that `now` falls in began.
    static func utcDay(_ now: Date) -> Date {
        Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 86400).rounded(.down) * 86400)
    }

    /// OpenRouter's free requests as a limit of the day: 50, or 1,000 once the account has bought $10 of credits. It
    /// resets at the next UTC midnight, written as the local time ("3:00am") the way the agents' screens write theirs.
    static func openRouterLimit(_ requests: Int, credits: Bool, now: Date = Date()) -> UsageGet.Limit {
        let allowed = credits ? 1000 : 50
        let reset = DateFormatter()
        reset.locale = Locale(identifier: "en_US_POSIX")
        reset.dateFormat = "h:mma"
        return UsageGet.Limit(
            kind: "day", percent: min(100, Double(requests) * 100 / Double(allowed)),
            resets: reset.string(from: utcDay(now).addingTimeInterval(86400)).lowercased(), requests: requests)
    }

    /// Adds OpenCode's spend and OpenRouter's free day to `result`. The day shows while OpenRouter's free models were
    /// used lately, at 0 when the count was read before the UTC day began.
    func withOpenCode(_ result: inout UsageGet.Result, now: Date = Date()) {
        refreshOpenCodeIfStale(now: now)
        let state = openCode.withLock { $0 }
        guard let readAt = state.readAt else { return }
        if let spend = state.spend {
            result.spend = ["opencode": spend]
            result.plansReadAt = (result.plansReadAt ?? [:]).merging(["opencode": readAt.timeIntervalSince1970]) { $1 }
        }
        guard state.openRouterLately else { return }
        let count = readAt >= Self.utcDay(now) ? state.openRouter : 0
        result.plans = (result.plans ?? [:]).merging([
            "openrouter": [
                Self.openRouterLimit(count, credits: settings[SettingKeys.openRouterCredits], now: now)
            ]
        ]) { $1 }
        result.plansReadAt = (result.plansReadAt ?? [:]).merging(["openrouter": readAt.timeIntervalSince1970]) { $1 }
    }
}
