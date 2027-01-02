import Foundation

/// What the user is saying in a call, until it is answered: the recognizer's words as they come and change.
struct CallHeard {
    /// The final words, and those that may still change.
    private var said = "", open = ""
    /// Words answered before they were final: they come once more as they become so.
    private var taken = ""
    /// What was said before, when it turned out that they go on.
    var held = ""

    var words: String { (said + open).trimmingCharacters(in: .whitespaces) }

    /// Returns whether they said something else than was known. Its marks don't count, which come as it becomes final.
    mutating func hear(_ text: String, isFinal: Bool) -> Bool {
        let before = letters, new = taken.isEmpty ? text : Self.after(taken, in: text)
        if isFinal { (said, open, taken) = (said + new, "", "") } else { open = new }
        return letters != before
    }

    private var letters: String { words.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// Takes all they said, to be answered.
    mutating func take() -> String {
        defer { self = CallHeard(taken: CallWords.joined(taken, open)) }
        return CallWords.joined(held, words)
    }
    init(taken: String = "") { self.taken = taken }

    /// `text` without the words it begins with that are `taken`. They may have changed a little as they became final:
    /// they are counted.
    private static func after(_ taken: String, in text: String) -> String {
        let count = taken.split(separator: " ").count, words = text.split(separator: " ")
        guard words.count > count else {
            // Chinese and Japanese are one word.
            let letters = text.trimmingCharacters(in: .whitespaces)
            return words.count == 1 && letters.count > taken.count + 2 ? String(letters.dropFirst(taken.count)) : ""
        }
        return " " + words.dropFirst(count).joined(separator: " ")
    }
}
