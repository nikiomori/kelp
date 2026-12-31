import AppKit
import Core

/// The message field of an empty workspace's page, from one built-in: what is typed there and goes with it, and what
/// the agent is to run with. What is typed stays when the page is made again.
@MainActor
package protocol StartField: AnyObject {
    /// The words, with their files over them and the settings at their end.
    var view: NSView { get }
    /// What opens under the field while a command or a file is named, as wide as the field.
    var list: NSView { get }
    /// Called when the words get the keys, and when they lose them.
    var onFocus: (Bool) -> Void { get set }
    func focus()
    /// Puts a line in the place of what is typed, with the caret after it.
    func put(_ line: String)
    /// Starts an agent with what is typed, also when that is nothing. `elsewhere`: in a new group.
    func start(_ agent: String, elsewhere: Bool)
}

/// Where a field is, whose it is, and how a chat is started from it. `start` returns false when none was, and says why.
package struct StartFieldPlace {
    package var workspace: Worktree, agent: String
    package var start: @MainActor (StartOrder) async -> Bool
}

/// A chat to start: with which agent, what is said first (`SessionCreate.pasted`) and the chats that names, which its
/// agent may read then, and what it runs with. nil leaves the agent to its own settings.
package struct StartOrder {
    package var agent: String, prompt: String?, pasted: [String]?, given: [String] = []
    package var model: String?, effort: String?, mode: ChatSetup.Mode?
    /// In a new group of the project, not here.
    package var elsewhere: Bool
    package init(
        agent: String, prompt: String? = nil, pasted: [String]? = nil, model: String? = nil, effort: String? = nil,
        mode: ChatSetup.Mode? = nil, elsewhere: Bool = false
    ) {
        (self.agent, self.prompt, self.pasted, self.elsewhere) = (agent, prompt, pasted, elsewhere)
        (self.model, self.effort, self.mode) = (model, effort, mode)
    }
}
