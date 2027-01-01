import Foundation
import NaturalLanguage

/// What the one who speaks for the agent answered (`SessionSpeak`): what is to be done, in one word, what is said
/// aloud, and for the agent its request. It is read as it is written, to speak the first sentence while the next comes.
struct CallReply: Equatable {
    enum Action: String, CaseIterable {
        /// They aren't through with what they say. It was nothing for the agent. They want silence.
        case wait = "WAIT", ignore = "IGNORE", quiet = "QUIET"
        /// Words alone: an answer, or news.
        case answer = "ANSWER", say = "SAY"
        /// The agent gets their request, at once when it changes what it works on. It stops.
        case give = "GIVE", change = "CHANGE", stop = "STOP"
        case bye = "BYE"

        var isSpoken: Bool { ![.wait, .ignore, .quiet].contains(self) }
    }
    /// nil as long as it can't be told.
    var action: Action?
    /// What is said aloud, as far as its sentences are whole.
    var sentences: [String] = []
    var request: String?
    private static let forAgent = "FOR THE AGENT:"

    init(_ text: String, isWhole: Bool) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let first = text.prefix { $0.isLetter }
        // "SAY" may be all there is of a longer word yet.
        guard isWhole || first.count < text.count else { return }
        action = Action(rawValue: String(first)) ?? (isWhole || text.contains(" ") ? .say : nil)
        guard let action else { return }
        var said =
            Action(rawValue: String(first)) == nil ? text[...] : text[first.endIndex...].drop { ":.,- \n".contains($0) }
        var isOpen = !isWhole
        if let agent = said.range(of: Self.forAgent) {
            let asked = said[agent.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            if isWhole, !asked.isEmpty { request = asked }
            (said, isOpen) = (said[..<agent.lowerBound], false)
        }
        if action.isSpoken { sentences = CallWords.sentences(String(said), isOpen: isOpen) }
    }

    /// The request as the agent gets it. Theirs is taken where the other one leaves out most of it or adds a lot.
    func request(for said: String) -> String {
        guard let request, request.count * 3 >= said.count, request.count <= said.count * 3 + 200 else { return said }
        return request
    }
}

/// What is said aloud, and what the one who speaks for the agent is told.
enum CallWords {
    /// The sentences of a text as they are spoken. Code and tables are for the eye, and of an address its site is said.
    /// The last one is left out while the text `isOpen`.
    static func sentences(_ text: String, isOpen: Bool = false) -> [String] {
        let text = text.replacing(/https?:\/\/(?:www\.)?([^\/\s)>]+)[^\s)>]*/) { String($0.1) }
        let blocks = ChatMarkdown.blocks(text, open: isOpen).filter { if case .table = $0 { false } else { true } }
        return ChatTranslation.sentences(blocks, open: isOpen)
            .map { String($0.characters).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.contains { $0.isLetter || $0.isNumber } }
    }

    /// The start of an answer, for an agent nobody speaks for: about as much as one listens to.
    static func short(_ text: String) -> [String] {
        var all = 0
        return sentences(text).prefix { line in
            defer { all += line.count }
            return all == 0 || all + line.count < 320
        }
    }

    /// The language of a sentence: the one the call is held in, or English, which agents like to answer in.
    static func language(of line: String, in call: String) -> String {
        guard call != "en" else { return call }
        let reader = NLLanguageRecognizer()
        reader.languageConstraints = [.english, NLLanguage(call == "zh" ? "zh-Hans" : call)]
        reader.processString(line)
        return reader.dominantLanguage == .english ? "en" : call
    }

    /// Whether `words` are more than a sound of listening, which doesn't stop who speaks.
    static func interrupts(_ words: String) -> Bool {
        let parts = words.split(whereSeparator: \.isWhitespace)
        return parts.count > 1 || words.unicodeScalars.count(where: \.properties.isIdeographic) > 2
    }

    /// Joins what was said before and after a pause.
    static func joined(_ first: String, _ next: String) -> String {
        [first, next].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: For the one who speaks

    static func said(_ words: String) -> String { "They said: “\(words)”" }
    static let silent = "They said no more for six seconds. Ask them to go on, or do what you have understood."
    static func cut(_ unheard: String) -> String { "They spoke over you and didn't hear: “\(unheard)”" }
    static func through(_ answer: String) -> String {
        answer.isEmpty
            ? "Your work is through, without an answer."
            : "Your work is through. Your answer in the chat: “\(clip(answer))”"
    }
    static func asks(_ question: String) -> String { "You ask them in the chat, and wait: “\(clip(question))”" }
    static func asksPermission(_ command: String) -> String {
        "You need their permission, by a click in the chat, for: \(clip(command, 400))"
    }
    static func works(_ seconds: Int, _ doing: String?) -> String {
        "\(seconds) seconds into your work, and they have heard nothing for a while. Now: \(doing ?? "thinking")"
    }
    static let notGiven = "Your work didn't get that request. They have to send it in the chat."
    static let failed = "Your work ended with an error."

    static func begins(project: String?, asked: String?, answer: String?, language: String, works: Bool) -> String {
        let speaks = Locale(identifier: "en").localizedString(forLanguageCode: language) ?? language
        var all = ["The call begins. They speak \(speaks)."]
        if let project { all.append("The project: \(project).") }
        if let asked { all.append("In the chat before they wrote: “\(clip(asked, 600))”.") }
        if let answer, !answer.isEmpty { all.append("Your last answer there: “\(clip(answer, 1500))”.") }
        all.append(works ? "You are at work on it." : "You are idle.")
        return all.joined(separator: " ") + " Say hello in two or three words."
    }

    /// The end of a long answer says what came of it, so that is kept too.
    private static func clip(_ text: String, _ most: Int = 5000) -> String {
        text.count <= most ? text : text.prefix(most / 2) + " … " + text.suffix(most / 2)
    }
}
