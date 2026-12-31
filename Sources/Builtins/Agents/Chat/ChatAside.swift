import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

extension AsideEvent: Pushed {
    package var key: String { ask }
    package static var forgottenWith: WatchTopic? { nil }
}

/// Questions about words of the chat, asked beside its work: a copy of the conversation answers, and the agent never
/// sees them. Closing the card forgets them.
struct ChatAside: Equatable {
    let quote: String
    /// What was asked, each with its answer once there is one.
    var said: [Said] = []
    struct Said: Equatable, Identifiable {
        let id: String, question: String
        var answer: String?
    }
    var conversation: String?, failed: String?

    var asking: Said? { said.last.flatMap { $0.answer == nil ? $0 : nil } }

    /// `text` as a quote in a message.
    static func quoted(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.isEmpty ? ">" : "> " + $0 }
            .joined(separator: "\n")
    }
    /// The last question with its answer, for the agent.
    var words: String? {
        guard let last = said.last, let answer = last.answer else { return nil }
        return Self.quoted(last.question + "\n\n" + answer)
    }
}

extension ChatModel {
    /// Only an agent that forks, on this Mac, answers aside.
    var canAskAside: Bool {
        canGoBack && AgentActions(app).canFork(id) && AgentCatalog.host(app.worktree(session?.worktreeId)) == nil
    }

    func ask(aside question: String) async {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines), ask = UUID().uuidString
        guard let aside, aside.asking == nil, !question.isEmpty else { return }
        self.aside?.said.append(.init(id: ask, question: question))
        self.aside?.failed = nil
        let (answer, error) = await app.tryCall(
            SessionAside(
                id: id, ask: ask, question: question, quote: aside.conversation == nil ? aside.quote : nil,
                conversation: aside.conversation))
        guard self.aside?.asking?.id == ask else { return }   // closed since
        guard let answer else {
            self.aside?.said.removeLast()
            self.aside?.failed = error
            return
        }
        self.aside?.said[aside.said.count].answer = answer.text
        self.aside?.conversation = answer.conversation
    }

    func closeAside() {
        if let ask = aside?.asking?.id { Task { await app.quiet(SessionAsideStop(ask: ask)) } }
        aside = nil
    }

    /// The menu over selected words.
    func menu(for words: String, _ field: ChatField.Handle) -> NSMenu {
        let menu = NSMenu()
        menu.add(String(localized: "Copy")) { copyText(words) }
        if canAskAside {
            menu.add(String(localized: "Ask Aside")) { [weak self] in
                self?.closeAside()
                self?.aside = ChatAside(quote: words)
            }
        }
        menu.add(String(localized: "Quote in Message")) { field.quote(words) }
        return menu
    }

    /// The menu over a link in the words, to a page or to a file they name.
    func menu(for link: URL) -> NSMenu {
        let menu = NSMenu(), isFile = link.isFileURL
        menu.add(isFile ? String(localized: "Open") : String(localized: "Open Link")) { [weak self] in
            self?.open(link)
        }
        menu.add(isFile ? String(localized: "Copy Path") : String(localized: "Copy Link")) {
            copyText(isFile ? link.path(percentEncoded: false) : link.absoluteString)
        }
        return menu
    }
}

/// The card they are asked and answered on, over the chat's right side.
struct ChatAsideCard: View {
    let model: ChatModel, aside: ChatAside, field: ChatField.Handle
    /// How tall what was said may grow before it scrolls.
    let room: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            HStack(spacing: Metrics.gapWide) {
                Image(systemName: "questionmark.bubble").font(.symbol(Metrics.iconSmall)).foregroundStyle(.secondary)
                Text("Aside").font(.chat(TextSize.body, weight: .semibold))
                Spacer(minLength: 0)
                Button {
                    model.closeAside()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(IconButtonStyle(String(localized: "Close")))
            }
            ViewThatFits(in: .vertical) {
                talk
                ScrollView { talk }.defaultScrollAnchor(.bottom)
            }
            .frame(maxHeight: room, alignment: .top).fixedSize(horizontal: false, vertical: true)
            if let failed = aside.failed {
                Text(verbatim: failed).font(.chat(TextSize.body)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ChatAsideField(model: model, placeholder: placeholder)
                .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gapWide)
                .background(
                    Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
            if aside.asking == nil, let words = aside.words, let conversation = aside.conversation {
                ButtonsRow(under: .leading) {
                    Button(String(localized: "Add to Message")) {
                        field.add(words)
                        model.closeAside()
                    }
                    Button(String(localized: "Open as Chat")) {
                        AgentActions(model.app).openEarlier(model.id, conversation)
                        model.closeAside()
                    }
                }
            }
        }
        .padding(Metrics.inset)
        .frame(maxWidth: Metrics.asideCard)
        .floatingCard(radius: Metrics.radiusXL)
    }

    private var placeholder: String {
        aside.said.isEmpty ? String(localized: "Your question") : String(localized: "Ask more")
    }

    private var talk: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            Text(verbatim: aside.quote).font(.chat(TextSize.body)).foregroundStyle(.secondary).lineLimit(3)
                .padding(.leading, Metrics.inset)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: Metrics.underline)
                }
            ForEach(aside.said) { said in
                Text(verbatim: said.question).font(.chat(TextSize.body, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                let text = said.answer ?? model.app.latest(AsideEvent.self, said.id)?.text ?? ""
                if text.isEmpty {
                    Text("Working").font(.chat(TextSize.body)).workingLight()
                } else {
                    AnswerText(
                        turn: "aside", blocks: model.told(text, open: said.answer == nil),
                        code: Color(nsColor: model.app.themes.codeInk), needle: "", model: model,
                        fadesOver: .cardGround, isWritten: said.answer == nil
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Its field: ↩ asks, ⎋ closes the card.
private struct ChatAsideField: NSViewRepresentable {
    let model: ChatModel, placeholder: String

    func makeNSView(context: Context) -> StartPrompt {
        let prompt = StartPrompt(
            placeholder: placeholder, accessibilityLabel: String(localized: "Your question"), size: TextSize.body)
        prompt.onReturn = { [model, weak prompt] text in
            guard model.aside?.asking == nil else { return }
            prompt?.value = ""
            Task {
                await model.ask(aside: text)
                if model.aside?.failed != nil, prompt?.value.isEmpty == true { prompt?.value = text }
            }
        }
        prompt.onCommand = { [model] command in
            guard command == #selector(NSResponder.cancelOperation(_:)) else { return false }
            model.closeAside()
            return true
        }
        prompt.onWindow = { [weak prompt] in prompt?.focus() }
        return prompt
    }
    func updateNSView(_ prompt: StartPrompt, context: Context) {
        prompt.size = TextSize.body * ChatText.scale
        if prompt.placeholder != placeholder { prompt.placeholder = placeholder }
    }
}
