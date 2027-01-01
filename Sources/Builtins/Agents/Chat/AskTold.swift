import Agents
import Core
import DesignKit
import Foundation
import KelpKit
import os

/// What the agents ask, in the language their chats are read in. It is made as a question comes, so that it is there
/// when someone looks, and the chat's card, the strip's, the rows and the phone say the same. What is picked goes back
/// in the agent's own words.
/// Limit: a banner comes before it is there, and says what the agent wrote.
@MainActor
@Observable
final class AskTold {
    static func of(_ app: AppModel) -> AskTold { app.part { AskTold(app) } }

    @ObservationIgnored private let app: AppModel
    /// nil where macOS can't.
    @ObservationIgnored var translator = ChatTranslation.mac
    @ObservationIgnored var reads = ChatTranslation.reading()
    /// By what was asked, then by its words as they were. A kilobyte each, so they stay until Kelp quits.
    private var told: [AskWords: [String: String]] = [:]
    @ObservationIgnored private var making: [AskWords: Task<[String: String], any Error>] = [:]
    /// A chat's switch isn't followed (`UIState`), so who turns one says so (`again`).
    private var turned = 0

    init(_ app: AppModel) { self.app = app }

    /// Follows the chats that ask something.
    func start() {
        track(owner: self) { [weak self] in
            self?.asked ?? []
        } changed: { [weak self] in
            self?.make($0)
        }
    }
    private var asked: [AskWords] {
        app.sessions.filter { $0.status == .waiting && isOn($0.id) }.flatMap(\.askWords)
    }
    private func isOn(_ id: String) -> Bool {
        _ = (turned, app.uiState.loaded)
        return ChatModel.isTranslated(id, in: app)
    }
    /// A chat's switch was turned, or the Mac has the languages now.
    func again() {
        turned += 1
        make(asked)
    }

    /// One that couldn't be made shows as it was asked.
    func make(_ asks: [AskWords]) {
        for asks in asks where told[asks] == nil {
            Task {
                do { try await made(asks) } catch { Logger.kelp("chat").error("translating a question: \(error)") }
            }
        }
    }

    /// The words of `asks` in the reader's language, by what they were. None when they are in it already.
    @discardableResult
    func made(_ asks: AskWords) async throws -> [String: String] {
        if let told = told[asks] { return told }
        guard let translator, let reads else { return [:] }
        let task = making[asks] ?? Task { try await ChatTranslation.asked(asks, to: reads, by: translator) }
        making[asks] = task
        defer { making[asks] = nil }
        let came = try await task.value
        told[asks] = came
        return came
    }

    /// The words of `asks` as the chat `id` shows them, by what they were: none where it is read as it was written,
    /// and none until all are there, so that they change once.
    func said(_ asks: [AskWords], in id: String) -> [String: String] {
        guard !asks.isEmpty, isOn(id) else { return [:] }
        let all = asks.compactMap { told[$0] }
        return all.count < asks.count ? [:] : all.reduce(into: [:]) { $0.merge($1) { said, _ in said } }
    }
    func said(by session: Session) -> [String: String] {
        session.asks(in: said(session.askWords, in: session.id))
    }

    /// The question as a row has it, on one line. nil where that is what the agent wrote.
    func line(_ session: Session) -> String? { said(by: session)[session.summary].map(AskLine.short) }

    /// `answer` as `said` has it.
    static func answer(_ answer: String, _ said: [String: String]) -> String {
        AskWords.told(answer, said, recommended: String(localized: "Recommended"))
    }
}
