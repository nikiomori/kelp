import Core
import DesignKit
import KelpKit
import SwiftUI

// Whom the words go to that are typed at the foot of a conversation: the manager about everything or about a goal, or
// the agent at a task.

extension OverviewPlace {
    /// Sends what is typed on `page`. What doesn't arrive is back in its field.
    func send(_ app: AppModel, on page: Page) {
        var said = drafts[page.key]?.said ?? Said()
        said.words = said.words.trimmingCharacters(in: .whitespacesAndNewlines)   // as its chat keeps them
        guard page.isTalk, !said.isBlank else { return }
        // Something only the terminal can take the answer to.
        if let chat = asking(page, app), !Self.takesWords(chat) { return app.workbench.focus(session: chat.id) }
        if page == .manager {
            guard !sending else { return }
            sending = true
        }
        let need = OverviewNeed.all(app).first { Page($0, app) == page && !isPast($0) && $0.takesWords }
        if let need, !answers.act(need, app: app, confirmed: true, { await self.hand(said, on: page, app) }) { return }
        drafts[page.key]?.said = Said()
        sent[page.key, default: []].append(
            TalkLine(id: UUID().uuidString, who: .user, words: said.words, files: said.files, at: Date()))
        if need == nil { Task { await hand(said, on: page, app) } }
        went()
    }

    /// Gives the words to whom they are for, and says whether they arrived.
    @discardableResult
    private func hand(_ said: Said, on page: Page, _ app: AppModel) async -> Bool {
        let arrived = await deliver(said, on: page, app)
        if page == .manager { sending = false }
        if !arrived {
            drafts[page.key, default: .init()].said.putBack(said)
            if let at = sent[page.key]?.lastIndex(where: { $0.words == said.words }) { sent[page.key]?.remove(at: at) }
        }
        return arrived
    }

    private func deliver(_ said: Said, on page: Page, _ app: AppModel) async -> Bool {
        func tell(_ tree: TaskTree, task: String? = nil) async -> Bool {
            await app.call(TreeSay(id: tree.id, words: said.words, task: task, files: said.given)) != nil
        }
        switch page {
        case .goal(let id):
            guard let tree = app.trees.first(where: { $0.id == id }) else { return false }
            if tree.state == .done {   // what is missing becomes a goal that goes on from this one
                let new = TreeNew(repoId: tree.repoId, words: said.words, after: tree.id, files: said.given)
                guard let goal = await app.call(new) else { return false }
                sent[page.key]?.removeAll { $0.words == said.words }   // they stand on the new one's page
                if self.page == page { show(.goal(goal.id)) }   // or they went elsewhere meanwhile
                return true
            }
            if tree.asks(in: app.workbench.overviewChat) == .answer, let question = tree.onlyQuestion {
                let answer = TreeAnswer(id: id, question: question.id, words: said.words, files: said.given)
                return await app.call(answer) != nil
            }
            return await tell(tree)
        case .task(let id, let task):
            guard let tree = app.trees.first(where: { $0.id == id }), let task = tree[task] else { return false }
            if task.state == .drafted { return await tell(tree, task: task.id) }
            guard let chat = app.chat(of: task) else { return await tell(tree) }
            return await Self.give(said, to: chat, app)
        case .lone(let id):
            guard let chat = app.session(id) else { return false }
            return await Self.give(said, to: chat, app)
        default:
            if let chat = app.workbench.overviewChat, chat.status == .waiting {
                return await Self.give(said, to: chat, app)
            }
            // Whoever writes here wants an answer here: that turns the talking on.
            if app.settings[SettingKeys.overviewTalk] != "everywhere" {
                let on = SettingsSet(key: SettingKeys.overviewTalk.key, value: .string("everywhere"))
                guard await app.call(on) != nil else { return false }
            }
            let agent = app.workbench.overviewChat?.agent ?? app.settings[SettingKeys.overviewAgent]
            let text = ChatDraft(text: said.words, files: said.files).message(to: agent)
            guard let chat = await app.call(OverviewSend(text: text)) else { return false }
            app.upsert(chat)
            return true
        }
    }

    /// The chat of `page` while it asks something.
    private func asking(_ page: Page, _ app: AppModel) -> Session? {
        let chat: Session? =
            switch page {
            case .manager: app.workbench.overviewChat
            case .task(let id, let task):
                app.trees.first { $0.id == id }?[task].flatMap { $0.state == .drafted ? nil : app.chat(of: $0) }
            case .lone(let id): app.session(id)
            default: nil
            }
        return chat?.status == .waiting ? chat : nil
    }
    /// Whether words answer what `chat` asks: a question that takes one's own, or a permission, which they turn down.
    private static func takesWords(_ chat: Session) -> Bool { chat.oneQuestion != nil || chat.asksPermission }

    /// Gives `chat` the user's words. At work it gets them with its next step, as from its own field.
    static func give(_ said: Said, to chat: Session, _ app: AppModel) async -> Bool {
        let text = ChatDraft(text: said.words, files: said.files).message(to: chat.agent)
        if chat.status == .waiting {
            if let asked = chat.oneQuestion {
                return await app.call(SessionAnswer(id: chat.id, answers: [asked: [text]])) == true
            }
            var no = SessionChoose("deny", to: chat, whole: chat.asksWhole)
            no.wordsFollow = true
            guard await app.call(no) == true else { return false }
        } else if chat.status == .working, !chat.answeredAtWork {
            return await app.call(SessionNext(id: chat.id, add: text)) != nil
        }
        return await app.call(SessionSend(id: chat.id, text: text, enter: true)) != nil
    }
}

extension OverviewNeed {
    /// Whether words answer it. A pull request stays to be merged, whatever its agent is told meanwhile, and new tasks
    /// to be started.
    fileprivate var takesWords: Bool {
        if case .chat(let chat) = self { chat.status == .waiting } else { !isNewTasks }
    }
}

extension OverviewPlace.Page {
    /// What stands in its empty field.
    @MainActor func hint(_ app: AppModel) -> String {
        let answer = String(localized: "Your answer"), different = String(localized: "What should be different?")
        func message(_ chat: Session?) -> String {
            guard let chat else { return String(localized: "Message the manager") }
            return chat.status == .waiting && !chat.asksPermission
                ? answer : String(localized: "Message \(app.catalog.name(chat.agent))")
        }
        switch self {
        case .goal(let id):
            guard let tree = app.trees.first(where: { $0.id == id }) else { return "" }
            if tree.state == .done { return String(localized: "Something’s missing? It becomes a task") }
            switch tree.asks(in: app.workbench.overviewChat) {
            case .answer where tree.onlyQuestion != nil: return answer
            case .plan, .changed: return different
            default: return String(localized: "Message the manager")
            }
        case .task(let id, let task):
            guard let task = app.trees.first(where: { $0.id == id })?[task] else { return "" }
            return task.state == .drafted ? different : message(app.chat(of: task))
        case .lone(let id): return message(app.session(id))
        default:
            return app.workbench.overviewChat == nil
                ? String(localized: "Say what you want, in your own words")
                : String(localized: "Say what you want, or ask how something is going")
        }
    }
}
