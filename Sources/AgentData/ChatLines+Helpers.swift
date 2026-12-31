import Core
import Foundation

/// The agents that a call starts, as oh-my-pi's file tells of them (`WorkLog.piHelpers`). An agent whose call waits for
/// the one it started needs none of this: the call's result ends it, with that one's words.
extension ChatLines {
    struct Helper {
        /// What the chat's row and the agent's own messages are found by.
        let id: String
        /// What it is called, if its call doesn't say.
        var kind: String?
        /// Whether it did what it was asked. nil while it works, also after the call that started it has ended.
        var done: Bool?
        var report: String?

        fileprivate var status: String { done.map { $0 ? "completed" : "failed" } ?? "running" }
        /// What the call's result says of it.
        var details: [String: Any] {
            ["progress": [["id": id, "agent": kind, "status": status, "report": report].compactMapValues { $0 }]]
        }
    }

    /// The agent that `call` started, while the call waits for it.
    static func started(_ helper: Helper, by call: String, at: Date) -> [String: Any] {
        [
            "type": "custom", "customType": "job_result", "timestamp": stamp(at),
            "data": ["toolName": "task", "toolCallId": call, "result": ["details": helper.details]]
        ]
    }

    /// How an agent went that worked on after its call.
    static func ended(_ helper: Helper, at: Date) -> [String: Any] {
        let job = ["agentId": helper.id, "status": helper.status, "resultText": helper.report]
        return [
            "type": "custom_message", "customType": "async-result", "timestamp": stamp(at),
            "details": ["jobs": [job.compactMapValues { $0 }]]
        ]
    }
}
