import Foundation

/// How many of the tasks' agents may work at once on one machine, whatever goals they are for, and how many do. A chat
/// the user started takes no place: it counts through the load it makes.
public struct AgentPlaces: Codable, Sendable, Equatable {
    /// The server, or nil for this Mac.
    public var host: String?
    /// The most at once, or nil while Kelp doesn't decide it (`SettingKeys.overviewLoad`).
    public var most: Int?
    /// Whether the machine has all the work it gets through. Then no second one starts.
    public var isBusy: Bool
    public var working = 0
    /// The tasks that could start, were there a place.
    public var waiting = 0

    public init(host: String? = nil, most: Int?, isBusy: Bool = false, working: Int = 0, waiting: Int = 0) {
        (self.host, self.most, self.isBusy, self.working, self.waiting) = (host, most, isBusy, working, waiting)
    }

    /// How many more may start now. One always may, or a Mac that is busy with other things would hold every task.
    public var free: Int {
        guard let most else { return .max }
        return max(0, (isBusy ? 1 : most) - working)
    }

    /// The places on a machine with so many cores: a build or a test run of an agent's keeps about three of them.
    public static func most(cores: Int) -> Int { min(8, max(2, cores / 3)) }
}
