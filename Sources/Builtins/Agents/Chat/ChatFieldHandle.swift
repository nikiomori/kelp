import AppKit
import Core
import DesignKit
import KelpKit

extension ChatField {
    /// What the pane does with the field from outside SwiftUI.
    @MainActor final class Handle {
        weak var prompt: StartPrompt?
        weak var list: ChatPicker?
        private var late = LateKeys()
        /// Where the caret was as the field went with the keyboard: its program ended or its host dropped.
        var left: Int?
        /// The chat, which is in the window before its field is.
        weak var chat: NSView?
        /// Takes files and images pasted into the field.
        var paste: ((NSPasteboard) -> Bool)?
        /// Asks for files to go with the message.
        var attach: (() -> Void)?
        /// The field of a message being changed, which takes what is pasted and dropped while the keys are in it.
        weak var changed: Handle?
        /// The one that takes what is typed over words of the page: the message being changed comes first.
        var written: Handle { changed ?? self }
        private(set) var hasKeys = false
        var isOnScreen: Bool { prompt?.window != nil }
        var onKeys: ((Bool) -> Void)?
        /// The view behind the conversation (`ChatBehind`).
        weak var behind: ChatBehind.Inside?
        func focus(atEnd: Bool = true) {
            if let prompt, prompt.window != nil { prompt.focus(atEnd: atEnd) } else { late.ask(in: chat?.window) }
        }
        /// False while the field isn't on screen yet: it starts with the chat's draft then.
        func insert(_ text: String) -> Bool {
            guard let prompt else { return false }
            prompt.append(text, after: prompt.value.last?.isWhitespace == true ? "" : " ")
            prompt.focus()
            return true
        }
        /// Adds words quoted from the chat in lines of their own; what follows them is typed under them.
        func quote(_ text: String) { add(ChatAside.quoted(text)) }
        func add(_ quote: String) {
            prompt?.append(quote + "\n\n", after: "\n\n")
            prompt?.focus()
        }
        /// Puts a message taken back before what is typed, as if typed there: ⌘Z still knows the rest. A field that
        /// isn't on screen starts with it later. Who types on meanwhile, here or in another pane, stays where they are.
        func putBack(_ message: ChatDraft, _ model: ChatModel) {
            let typed = model.draft.text
            model.draft.putBack(message)
            guard let prompt else { return }
            if typed.isEmpty {
                prompt.value = model.draft.text   // typed there, a number would mark an answer
            } else {
                prompt.replace(NSRange(), with: String(model.draft.text.dropLast(typed.count)))
            }
            if !isElsewhere { prompt.focus(atEnd: typed.isEmpty) }
        }
        /// Whether something outside the chat has the keys.
        private var isElsewhere: Bool {
            guard let chat, let window = chat.window, !window.keysAreFree else { return false }
            return (window.firstResponder as? NSView)?.isDescendant(of: chat) != true
        }
        /// The field it is for, and the list over it.
        func hold(_ prompt: StartPrompt, _ list: ChatPicker) {
            (self.prompt, self.list) = (prompt, list)
            prompt.onFocus = { [weak self] in
                self?.hasKeys = $0
                self?.onKeys?($0)
            }
            prompt.onWindow = { [weak self, weak prompt] in
                guard let self, let prompt, let window = prompt.window else { return }
                if late.come(in: window) {
                    prompt.focus()
                } else if let left, window.keysAreFree {   // nothing else took the keyboard since
                    prompt.focus()
                    prompt.caret = left
                }
                left = nil
            }
        }
        func send() { if let prompt { prompt.onReturn?(prompt.value) } }
        var now = false   // ⌘↩, while it sends
        /// Puts a row of the list in the place of the word it completes, and sends one that needs no more words.
        func take(_ row: ChatPick.Row, run: Bool = true) {
            guard let prompt, let list, let pick = list.pick else { return }
            let alone = pick.range.length == (prompt.value as NSString).length
            prompt.replace(pick.range, with: row.insert)
            list.took(row)
            if run, row.runs, alone { send() }
        }
    }

    /// How wide `text` is on one line. nil for more than a line.
    static func width(of text: String) -> CGFloat? {
        guard !text.contains(where: \.isNewline) else { return nil }
        let words = text as NSString
        return ceil(words.size(withAttributes: [.font: NSFont.chat(TextSize.reading)]).width) + Metrics.gapTight
    }
}
