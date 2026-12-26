import Foundation

/// What a chat's agent works toward, as its conversation's file says: the goal it was set and the plan it keeps.
public struct ChatAims: Codable, Sendable, Equatable {
    /// A part of the plan. Only oh-my-pi names its parts; another agent's plan is one part with no name.
    public struct Phase: Codable, Sendable, Equatable {
        public var name: String?
        public var items: [SessionPlan.Item]
        public init(name: String? = nil, items: [SessionPlan.Item]) {
            self.name = name
            self.items = items
        }
        public var done: Int { items.count { $0.state == .done } }
    }
    public struct Goal: Codable, Sendable, Equatable {
        public var text: String
        /// When the work on it began, with the time it stood still left out.
        public var since: Date?
        /// How long was worked on it, while it is paused.
        public var paused: Double?
        public var tokens: Int?
        public init(_ text: String, since: Date? = nil, paused: Double? = nil, tokens: Int? = nil) {
            self.text = text
            self.since = since
            self.paused = paused
            self.tokens = tokens
        }
    }

    public var plan: [Phase]
    public var goal: Goal?
    public init(plan: [Phase] = [], goal: Goal? = nil) {
        self.plan = plan
        self.goal = goal
    }
    /// The whole plan, with no parts.
    public var steps: SessionPlan { SessionPlan(plan.flatMap(\.items)) }
}
