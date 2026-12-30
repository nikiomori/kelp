import Core
import Foundation
import KelpKit

// What goes to the agent amid its turn: Stop, and a message that doesn't wait for the turn's end.
extension ChatModel {
    /// Sends a held message at once, amid the agent's turn.
    func sendNow(_ text: String) async {
        guard !sendsEdit, await takeBack(text) else { return }
        await sendAmid(text)
    }
    /// It is no answer to what the agent asks by then.
    private func sendAmid(_ text: String) async {
        if asks == nil, await deliver(text, command: false) { return }
        _ = await app.call(SessionNext(id: id, add: text))   // not taken: the banner says why, and it is held
    }

    /// Stops the turn, or closes what the agent asks, and returns what the agent took back for it, as it was written.
    /// Only OpenBot stops a bot.
    @discardableResult
    func stop() async -> ChatDraft? {
        guard !isBot else { return nil }
        let text: String
        do {
            guard let back = try await app.get(SessionStop(id: id, takes: true)) else { return nil }
            text = back
        } catch is CancellationError {
            return nil
        } catch {
            refused(error)
            return nil
        }
        sending.removeAll { "\n\(text)\n".contains("\n\($0)\n") }   // each message in it is on lines of its own
        await refresh()   // the conversation is without it now
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return lastSent.flatMap { $0.text == words ? $0.draft : nil } ?? ChatDraft(sent: words)
    }

    /// Says why it wasn't stopped. Agents that only their own agent can stop, it is asked to: by the user's click, as
    /// that takes a turn.
    private func refused(_ error: Error) {
        guard (error as? RPCError)?.isAgentsWork == true else {
            return Banner.show(AppModel.message(error), style: .error)
        }
        let name = app.catalog.name(session?.agent)
        Banner.show(
            String(localized: "Only \(name) can stop the agents it started."), style: .error,
            action: (
                String(localized: "Ask \(name) To"),
                { [weak self] in
                    Task { await self?.sendAmid(String(localized: "Stop the agents you started.")) }
                }
            ),
            while: { [weak self] in self?.session?.runningSubagents.isEmpty == false })
    }
}
