import Foundation

/// An agent's plan, waiting for the user's yes: what the row says then. Its words "Allow starting" make it a permission
/// wherever one is answered, and "No" goes on planning.
public enum PlanAsk {
    public static let question = "Allow starting with this plan?"
    /// The tool Claude Code asks it with, whose name oh-my-pi's review comes under too.
    public static let tool = "ExitPlanMode"
}
