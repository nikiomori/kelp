import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// The chat's own field on the page of an empty workspace (`StartField`): files, commands, the mode and the model are
/// there before the chat is. What is typed is kept as a chat's is, by the workspace.
@MainActor
final class ChatStart: StartField {
    let model: ChatModel
    let view: NSView, list: NSView
    private let field = ChatField.Handle()
    var onFocus: (Bool) -> Void {
        get { field.onKeys ?? { _ in } }
        set { field.onKeys = newValue }
    }

    init(_ place: StartFieldPlace, _ app: AppModel) {
        model = ChatModel(id: place.workspace.id, app: app)
        model.beginning = ChatBeginning(place, app)
        let picker = ChatPicker(model: model), words = ChatStartView(model: model, field: field)
        words.show(ChatWriting(model: model, field: field, picker: picker))
        let list = GrownView()
        list.show(ChatStartList(picker: picker) { [field] in field.take($0) })
        (view, self.list) = (words, list)
        field.chat = view
        if model.takesFiles {
            field.paste = { [weak words] in words?.paste($0) ?? false }
            field.attach = { [weak words] in Task { await words?.choose() } }
        }
        Task { [model] in await model.readBeginning() }
    }

    func focus() { field.focus() }
    func put(_ line: String) {
        field.prompt?.value = line
        field.focus()
    }
    func start(_ agent: String, elsewhere: Bool) {
        field.begin(model.draft, model, with: agent, elsewhere: elsewhere)
    }
}

extension ChatField.Handle {
    /// Starts a chat with `draft`. Its words stay in the field till the chat is there; what is typed meanwhile stays.
    func begin(_ draft: ChatDraft, _ model: ChatModel, with agent: String? = nil, elsewhere: Bool = false) {
        Task {
            guard await model.begin(draft, with: agent, elsewhere: elsewhere) else { return }
            let left = model.draft.without(draft)
            prompt?.value = left.text
            model.draft = left
            model.keepDraft()
        }
    }
}

private struct ChatStartList: View {
    let picker: ChatPicker, take: (ChatPick.Row) -> Void
    var body: some View {
        VStack(spacing: 0) { if picker.isOpen { ChatPickList(picker: picker, take: take) } }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A SwiftUI view that is as high as it comes to be in the width AppKit gives it.
class GrownView: NSView {
    private lazy var height = heightAnchor.constraint(equalToConstant: 0)

    func show(_ content: some View) {
        let sized = content.fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { [weak self] in self?.height.constant = $0 }
        let host = NSHostingView(rootView: sized.frame(maxHeight: .infinity, alignment: .top))
        host.sizingOptions = []
        pin(host)
        height.isActive = true
    }
}

/// The words of the page's field, which take what is dropped on them and pasted.
private final class ChatStartView: GrownView {
    private let model: ChatModel, field: ChatField.Handle
    private lazy var dropHint = DropHint()

    init(model: ChatModel, field: ChatField.Handle) {
        (self.model, self.field) = (model, field)
        super.init(frame: .zero)
        if model.takesFiles { registerForDraggedTypes(NSPasteboard.PasteboardType.toAMessage) }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The page goes, and may be made again at once: what is typed is kept without the moment's wait.
    override func viewWillMove(toWindow window: NSWindow?) {
        super.viewWillMove(toWindow: window)
        guard window == nil else { return }
        model.keepDraft()
        model.voice.left(model)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        dropHint.show(over: self)
        return .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingExited(_ sender: NSDraggingInfo?) { dropHint.hide() }
    override func draggingEnded(_ sender: NSDraggingInfo) { dropHint.hide() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        Dropped.take(
            sender.draggingPasteboard, inTerminal: false,
            .init(
                files: { [weak self, model] in $1 ? model.draft.add($0) : self?.put($0) }, words: insert,
                keys: { [field] in field.focus() }
            ) { [model] isIn in
                if !isIn { PaneView.notAdded(to: model.app.catalog.name(model.session?.agent)) }
            })
    }

    private func put(_ files: [String]) {
        guard !files.isEmpty else { return }
        model.draft.add(files)
        field.focus()
    }
    private func insert(_ words: String) {
        model.draft.paste(words)
        _ = field.insert(words)
    }
    func paste(_ board: NSPasteboard) -> Bool { Dropped.paste(board, put) }
    func choose() async { put(await PaneView.choose(window).map(\.path)) }
}
