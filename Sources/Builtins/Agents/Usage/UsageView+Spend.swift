// The foot's rows that aren't an agent's plan: what OpenCode spent, and OpenRouter's free requests today.
import Core
import CoreUsage
import Foundation

extension UsageView {
    /// Whether the row has something to show: some of a limit used, a request this month for a row of spend, or
    /// OpenRouter's free day, which the daemon sends only while its free models were used lately ("0 of 50").
    nonisolated static func used(_ row: Row) -> Bool {
        (row.main?.used ?? 0) > 0 || (row.spend?.requests ?? 0) > 0 || row.id == openRouterID
    }

    /// The one spelling of money in the limits, "$3.40".
    nonisolated static func money(_ dollars: Double) -> String {
        dollars.formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }

    /// OpenRouter's free requests today, a row of its own because every agent with the same key spends them.
    nonisolated static func openRouter(
        _ usage: UsageGet.Result, credits: Bool, name: (String) -> String
    ) -> [Row] {
        guard let limits = usage.plans?[openRouterID], let day = limits.first else { return [] }
        var row = Row(id: openRouterID, name: name(openRouterID), fullName: name(openRouterID))
        row.readAt = usage.plansReadAt?[openRouterID].map { Date(timeIntervalSince1970: $0) }
        row.lines = lines(limits)
        let allowed = credits ? 1000 : 50, requests = day.requests ?? 0
        row.notes =
            [
                String(localized: "\(requests) of \(allowed.formatted()) requests today"),
                String(localized: "Counted from OpenCode, pi and oh-my-pi on this Mac, from midnight UTC.")
            ] + (credits ? [] : [String(localized: "1,000 a day once the account has $10 of credits.")])
        row.free = "\(requests)/\(allowed)"
        return [row]
    }
    nonisolated static let openRouterID = "openrouter"
}
