import Foundation

// session.stepResult: what one step of a chat came to, asked for when it is opened.

/// Returns what a step of a chat printed or changed (`SessionConversation.Step.id`), or one of its pictures. An edit
/// that waits to be allowed has the lines it would change. nil when the conversation has nothing of it.
public struct SessionStepResult: InternalMethod {
    public static let name = "session.stepResult"
    public struct Output: Codable, Sendable, Equatable {
        /// What the tool gave back, as text. Its start and end when it is longer than `SessionStepResult.longest`.
        public var text: String?
        /// The lines an edit changed, each with its "+", "-" or " ".
        public var lines: [String]?
        /// The picture asked for: a PNG, JPEG, WebP or GIF file's bytes.
        public var picture: Data?
        public init(text: String? = nil, lines: [String]? = nil, picture: Data? = nil) {
            self.text = text
            self.lines = lines
            self.picture = picture
        }
    }
    public typealias Result = Output?
    /// The most characters of text returned.
    public static let longest = 200_000
    public var id: String, step: String
    /// Which of the step's pictures to return, from 0, in place of its text.
    public var picture: Int?
    public init(id: String, step: String, picture: Int? = nil) {
        self.id = id
        self.step = step
        self.picture = picture
    }
}
