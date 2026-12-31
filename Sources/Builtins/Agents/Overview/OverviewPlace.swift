import AppKit
import Core
import DesignKit
import KelpKit
import Observation
import SwiftUI

/// What the page shows, and what the user has begun to answer there.
@MainActor @Observable
final class OverviewPlace {
    enum Page: Hashable {
        /// Whatever comes up by itself: the first thing that waits for the user, or else the manager. In a narrow
        /// window it is the list.
        case desk
        /// The conversation with the manager, a goal's, a task's by its goal and its own id, and that of a chat at no
        /// task.
        case manager
        case goal(String), task(String, String), lone(String)
        /// The manager's own chat, with all it did.
        case chat
        /// What goes into the projects, and in which order.
        case merges
        case today, week
        /// What looks after the tasks beside the manager.
        case helpers
        /// What the manager knows about a project, by its id.
        case project(String)

        /// Where something that waits for the user is said.
        @MainActor init(_ need: OverviewNeed, _ app: AppModel) {
            switch need {
            case .goal where need.isNewTasks: self = .manager   // they stand under what they were made of
            case .goal(let tree, _): self = .goal(tree.id)
            case .draft(let tree, let task): self = .task(tree.id, task.id)
            case .chat(let chat): self = Page(of: chat, app)
            }
        }
        /// The conversation of a chat: its task's, where it has one.
        @MainActor init(of chat: Session, _ app: AppModel) {
            if chat.role == .overview {
                self = .manager
            } else if let (tree, task) = Self.task(of: chat, app) {
                self = .task(tree.id, task.id)
            } else {
                self = .lone(chat.id)
            }
        }
        /// The task a chat is at, and its goal.
        @MainActor private static func task(of chat: Session, _ app: AppModel) -> (tree: TaskTree, task: TreeTask)? {
            app.trees.lazy.filter { $0.state != .stopped }.compactMap { tree in
                tree.tasks.first { $0.state != .dropped && app.chat(of: $0)?.id == chat.id }.map { (tree, $0) }
            }.first
        }
        /// What is typed on it is kept by this (`drafts`).
        var key: String {
            switch self {
            case .goal(let id), .lone(let id), .project(let id): id
            case .task(let tree, let task): "\(tree)/\(task)"
            default: ""
            }
        }
        /// Whether somebody can be written to on it.
        var isTalk: Bool {
            switch self {
            case .manager, .goal, .task, .lone: true
            default: false
            }
        }
    }
    /// What was typed and picked on a page and isn't sent yet, so going to another one loses nothing.
    struct Draft: Equatable {
        var said = Said()
        var words: String {
            get { said.words }
            set { said.words = newValue }
        }
        /// The tasks to leave out, and the answers by question.
        var out: Set<String> = [], picked: [Int: String] = [:]
    }
    var drafts: [String: Draft] = [:]
    /// What was sent from a page and isn't in its conversation yet.
    var sent: [String: [TalkLine]] = [:]
    /// True while what was typed for the manager is being handed over: its first message starts its chat.
    @ObservationIgnored var sending = false
    let answers = OverviewAnswers(), reader: TalkReader
    /// The pages about the projects as they were read last, so one is there at once when it's opened again.
    var known: [String: ProjectPage.Result] = [:]
    private(set) var page: Page
    /// What stands there now, also where that came up by itself.
    private(set) var open = Page.manager
    /// The tasks of the goal are shown over its conversation.
    var showsTasks = false
    /// The question that came up, and which it was in the list, so the one that takes its place comes next.
    private(set) var chosen: String?
    @ObservationIgnored private var at = 0
    private var putOff: Set<String> = []
    /// Counts the times the user went to something here, which takes the keyboard then. What comes up by
    /// itself doesn't: someone may be typing.
    private(set) var steps = 0

    /// The manager's chat while it is shown, and whether it takes the keyboard as it comes there.
    @ObservationIgnored weak var pane: ManagerPane?
    @ObservationIgnored var wantsChat = false

    init(_ page: Page = .desk, reader: TalkReader = TalkReader()) {
        self.page = page
        self.reader = reader
    }

    func show(_ page: Page) {
        (self.page, showsTasks) = (page, false)
        went()
    }
    func show(_ need: OverviewNeed, _ app: AppModel) {
        putOff.remove(need.question)
        show(Page(need, app))
    }
    func went() { steps += 1 }
    /// Goes back: from the tasks to their goal, and from anything the user went to. False where they went nowhere.
    @discardableResult func back() -> Bool {
        if showsTasks {
            showsTasks = false
            return true
        }
        guard page != .desk else { return false }
        show(.desk)
        return true
    }
    /// Keeps what is typed on `page` with it, and the page that came up there while something is.
    func keep(_ said: Said, on page: Page) {
        guard said != drafts[page.key]?.said ?? Said() else { return }
        drafts[page.key, default: .init()].said = said
        if !said.isBlank { stay() }
    }
    /// Keeps what came up by itself there: the user writes to it, or answered it.
    func stay() { if page == .desk { page = open } }
    /// The user comes back to the page. With the manager there and nothing typed, what waits for them comes up.
    func rest() { if page == .manager, drafts[""]?.said.isBlank != false { page = .desk } }

    /// Leaves the page of a goal or a chat that is gone (one of `ids`), and of the goal's task. The user didn't ask
    /// for that, so it takes no keyboard, and what they had begun there is in the field for the manager.
    func leave(_ ids: Set<String>) {
        for (key, draft) in drafts where ids.contains(String(key.prefix { $0 != "/" })) {
            drafts[key] = nil
            if !draft.said.isBlank { drafts["", default: .init()].said.putBack(draft.said) }
        }
        switch page {
        case .goal(let id), .task(let id, _), .lone(let id): if ids.contains(id) { (page, showsTasks) = (.desk, false) }
        default: break
        }
    }

    /// What to show now, with `needs` waiting for the user.
    func now(_ needs: [OverviewNeed], _ app: AppModel) -> Page {
        guard page == .desk else { return page }
        return stop(in: needs).map { Page(needs[$0], app) } ?? .manager
    }
    /// Which of `needs` comes up: the one that did before, or the next that is neither put off nor answered. With none
    /// it's nil.
    func stop(in needs: [OverviewNeed]) -> Int? {
        if let chosen, let at = needs.firstIndex(where: { $0.id == chosen }), !isPast(needs[at]) { return at }
        let open = needs.indices.filter { !isPast(needs[$0]) }
        return open.first { $0 >= at } ?? open.first
    }
    /// Whether it was answered, or left for later.
    func isPast(_ need: OverviewNeed) -> Bool { putOff.contains(need.question) || answers.sent(need) }
    /// Keeps the question there while others come before it in the list.
    func hold(_ now: Page, _ needs: [OverviewNeed]) {
        if open != now { open = now }
        guard page == .desk, let index = stop(in: needs) else { return }
        if chosen != needs[index].id { chosen = needs[index].id }
        at = index
    }
    /// Leaves a question for later: the next one comes up, and it stays in the list.
    func putOff(_ need: OverviewNeed) {
        putOff.insert(need.question)
        if page != .manager { (page, showsTasks) = (.desk, false) }   // the manager's own chat goes on under it
    }
}

/// Agents Overview's page as a view that fills the room it's given and asks for none. ↩ in its empty field gives the
/// main answer of what is open (`answer`), and so it does while the page itself has the keyboard. Esc goes back.
final class OverviewPageHost: NSHostingView<AnyView> {
    private let place: OverviewPlace
    private var wantsFocus = false

    init(_ page: some View, place: OverviewPlace) {
        self.place = place
        super.init(
            rootView: AnyView(page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)))
        sizingOptions = []
    }
    @available(*, unavailable) required init(rootView: AnyView) { fatalError("made with a place") }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a nib") }

    override var acceptsFirstResponder: Bool { true }
    /// Takes the keyboard, at once or as soon as it is shown.
    func focus() {
        wantsFocus = window == nil
        window?.makeFirstResponder(self)
    }
    /// Gives the main answer there is, as ↩ does.
    @discardableResult func answer() -> Bool {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window?.windowNumber ?? 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36)
        return event.map { super.performKeyEquivalent(with: $0) } ?? false
    }
    /// Takes the keyboard for what the user went to, unless a field has it, on the page or elsewhere.
    func follow() {
        layoutSubtreeIfNeeded()   // a field typed in goes with its question, and its keyboard then goes to nothing
        guard let first = window?.firstResponder, (first as? NSTextView)?.isEditable != true,
            first === window || (first as? NSView)?.isDescendant(of: self) == true
        else { return }
        focus()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, wantsFocus { focus() }
    }

    /// SwiftUI's view keeps Esc to itself, so it is taken before that.
    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "\u{1b}", place.back() { return }
        if event.isReturn, event.isARepeat || performKeyEquivalent(with: event) { return }
        super.keyDown(with: event)
    }
    /// In a field ↩ is the field's, and in the chat beside the page it is that chat's. Held down it answers nothing.
    /// While the manager's chat is there it starts the new tasks by that field's rule.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.isReturn, event.isARepeat || window?.firstResponder !== self { return false }
        if event.isReturn, let pane = place.pane, pane.window != nil, let chat = pane.session.pane.chat?.model,
            chat.asks == nil, !chat.newTasks.isEmpty
        {
            chat.startNewTasks()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

extension NSEvent {
    fileprivate var isReturn: Bool {
        type == .keyDown && charactersIgnoringModifiers == "\r"
            && modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
    }
}

/// The line under a list that is folded, "9 more", or under one unfolded, "Show Less".
struct FoldLine: View {
    /// How many rows are folded; 0 once they are shown.
    let rest: Int
    let indent: CGFloat, height: CGFloat
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack {
                if rest > 0 { Text("\(rest) more") } else { Text("Show Less") }
                Spacer(minLength: 0)
            }
            .font(.ui(TextSize.caption).monospacedDigit()).foregroundStyle(.secondary)
            .padding(.leading, indent).padding(.trailing, Metrics.inset)
            .frame(minHeight: height).contentShape(Rectangle())
        }
        .buttonStyle(PointerButtonStyle(flush: true))
    }

    /// How many of `count` rows to show folded to `most`. One row more than fits is shown rather than folded: the line
    /// would take its place.
    static func shown(_ count: Int, most: Int) -> Int { count == most + 1 ? count : min(count, most) }
}

/// What the user says: words, and pictures by their files on this Mac.
struct Said: Equatable {
    var words = "", files: [String] = []
    var isBlank: Bool { files.isEmpty && words.allSatisfy(\.isWhitespace) }
    /// The pictures as a call takes them.
    var given: [String]? { files.isEmpty ? nil : files }
    /// Puts back what didn't arrive, before what was said since.
    mutating func putBack(_ said: Said) {
        words = [said.words, words].filter { !$0.isEmpty }.joined(separator: " ")
        files = said.files + files
    }
}
