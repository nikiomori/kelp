import Core
import DesignKit
import KelpKit
import SwiftUI

/// The answers given so far to a dialog of several questions, gone through one after another and sent together.
struct ChatSheet: Equatable {
    let questions: [SessionQuestion]
    private(set) var index = 0
    /// By question: the options ticked, and an answer in the user's own words, which stands in their place.
    private var ticked: [Int: Set<Int>] = [:]
    private var own: [Int: String] = [:]

    init(_ questions: [SessionQuestion]) { self.questions = questions }

    var question: SessionQuestion { questions[index] }
    var isLast: Bool { index == questions.count - 1 }
    var typed: String? { own[index] }
    func isTicked(_ option: Int) -> Bool { own[index] == nil && ticked[index]?.contains(option) == true }
    var isAnswered: Bool { !answer(index).isEmpty }

    /// The question with its place among them, when there are several.
    var title: String { title(question.question) }
    func title(_ question: String) -> String {
        guard questions.count > 1 else { return question }
        return String(localized: "\(index + 1) of \(questions.count)") + " · " + question
    }

    /// Ticks an option. In a question of one answer it takes the place of the one before; in the others a second click
    /// takes it off.
    mutating func tick(_ option: Int) {
        guard question.options.indices.contains(option) else { return }
        own[index] = nil
        if question.several {
            ticked[index, default: []].formSymmetricDifference([option])
        } else {
            ticked[index] = [option]
        }
    }
    /// The answer a digit picks, of the `count` a question has.
    static func answer(_ typed: String, of count: Int) -> Int? {
        Int(typed).flatMap { $0 > 0 && $0 <= count ? $0 - 1 : nil }
    }
    /// The arrows pick in a question of one answer, starting with the first. With several to tick they do nothing.
    mutating func move(_ by: Int) {
        guard !question.several else { return }
        let count = question.options.count
        tick(ticked[index]?.first.map { ($0 + by + count) % count } ?? 0)
    }
    mutating func say(_ words: String) { own[index] = words }

    mutating func back() { go(to: index - 1) }
    mutating func forward() { if isAnswered { go(to: index + 1) } }
    private mutating func go(to next: Int) {
        if questions.indices.contains(next) { index = next }
    }

    private func answer(_ index: Int) -> [String] {
        own[index].map { [$0] } ?? (ticked[index] ?? []).sorted().map { questions[index].options[$0].label }
    }
    /// Every answer, by its question's words. nil while one is missing.
    var answers: [String: [String]]? {
        let all = questions.indices.map { (questions[$0].question, answer($0)) }
        return all.contains { $0.1.isEmpty } ? nil : Dictionary(all) { $1 }
    }
}

/// The answer ↩ takes: the arrows move it, and its number marks it. A message may begin with a number too ("2 tries are
/// enough"), so ↩ takes the answer only while nothing follows.
extension ChatModel {
    /// Moves the answer ↩ picks, and says whether there was one to move.
    func move(_ by: Int) -> Bool {
        if sheet != nil {
            sheet?.move(by)
            return true
        }
        guard case .choices(let labels)? = asks else { return false }
        moved = ((chosen ?? (by > 0 ? -1 : 0)) + by + labels.count) % labels.count
        return true
    }

    /// Marks the answer whose number was typed first. True when it isn't to stay in the field: where several can be
    /// ticked, each number ticks its own.
    func marks(_ typed: String) -> Bool {
        guard let index = answer(numbered: typed) else { return false }
        moved = index
        sheet?.tick(index)
        return sheet?.question.several == true
    }

    /// Whether `text` is no message but the number that marked an answer.
    func isNumber(_ text: String) -> Bool {
        guard let index = answer(numbered: text) else { return false }
        return sheet?.isTicked(index) ?? (index == moved)
    }

    /// Whether ↩ takes the chosen answer: there is nothing to send, or only the number that marked it.
    var returnAnswers: Bool {
        comments.isEmpty && (draft.isEmpty || draft.files.isEmpty && isNumber(draft.text))
    }

    /// Whether what is asked came just now: words that were on their way to the agent then are no answer to it.
    var asksAnew: Bool { asks != nil && !isArmed }

    private func answer(numbered typed: String) -> Int? {
        if let sheet { return ChatSheet.answer(typed, of: sheet.question.options.count) }
        guard case .choices(let labels)? = asks else { return nil }
        return session?.keys(of: labels).firstIndex(of: typed)
    }
}

/// The questions in one card, one at a time, with Back and Next.
struct QuestionsCard: View {
    let model: ChatModel, sheet: ChatSheet, said: [String: String]
    static let next = String(
        localized: "Next (button)", defaultValue: "Next", comment: "Goes on to the next of the agent’s questions")

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            AskTitle(text: sheet.title(said[sheet.question.question] ?? sheet.question.question))
            VStack(spacing: 0) {
                ForEach(Array(sheet.question.options.enumerated()), id: \.offset) { index, option in
                    AnswerRow(
                        key: "\(index + 1)", label: option.label, note: option.about, said: said,
                        chosen: sheet.isTicked(index), ticked: sheet.question.several ? sheet.isTicked(index) : nil
                    ) { if model.isArmed { model.sheet?.tick(index) } }
                }
            }
            if let typed = sheet.typed {
                Text(verbatim: typed).font(.chat(TextSize.reading)).textSelection(.enabled)
                    .padding(.horizontal, Metrics.gapWide)
            }
            HStack(spacing: Metrics.gapWide) {
                Spacer(minLength: 0)
                if sheet.index > 0 { Button(String(localized: "Back")) { model.sheet?.back() } }
                Button(sheet.isLast ? String(localized: "Send") : Self.next) { model.nextQuestion() }
                    .buttonStyle(.borderedProminent).disabled(!sheet.isAnswered || !model.isArmed)
            }
            .padding(.horizontal, Metrics.gapWide)
        }
    }
}
