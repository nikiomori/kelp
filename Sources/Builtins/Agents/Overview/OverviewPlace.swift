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
        /// The list, where one thing that waits for the user is open (`stop`).
        case desk
        /// The chat with the agent that manages the goals.
        case chat
        case goal(String)
        /// A task's whole way (`TaskStage`), by its goal and its own id.
        case task(String, String)
        /// What goes into the projects, and in which order.
        case merges
        case today, week
        /// What looks after the tasks beside the manager.
        case helpers
        /// What the manager knows about a project, by its id.
        case project(String)
    }
    /// What was typed and picked for a goal, or typed about a project, and isn't sent yet, so going to another question
    /// loses nothing.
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
    /// The pages about the projects as they were read last, so one is there at once when it's opened again.
    var known: [String: ProjectPage.Result] = [:]
    /// The tasks at work whose steps are open, by `OverviewWork.id`.
    var unfolded: Set<String> = []
    private(set) var page: Page
    /// The question that is open, and which it was in the list, so the one that takes its place comes next.
    private(set) var chosen: String?
    @ObservationIgnored private var at = 0
    private var putOff: Set<String> = []
    /// Counts the times the user went to something here, which takes the keyboard then. What comes up by
    /// itself doesn't: someone may be typing.
    private(set) var steps = 0
    /// Whether the user is in the field of a goal's page, with words there or not yet.
    @ObservationIgnored var isTyping = false

    /// The manager's chat while it is shown, and whether it takes the keyboard as it comes there.
    @ObservationIgnored weak var pane: ManagerPane?
    @ObservationIgnored var wantsChat = false

    init(_ page: Page = .desk) { self.page = page }

    func show(_ page: Page) {
        self.page = page
        went()
    }
    func show(_ need: OverviewNeed) {
        put(need)
        went()
    }
    private func put(_ need: OverviewNeed) {
        (page, chosen) = (.desk, need.id)
        putOff.remove(need.question)
    }
    func went() { steps += 1 }
    /// Goes back to the list. False where that is shown already.
    @discardableResult func back() -> Bool {
        guard page != .desk else { return false }
        show(.desk)
        return true
    }

    /// Leaves the page of a goal that is gone, or whose answer wasn't taken, and that of its task, for the question.
    /// The user didn't ask for that, so it takes no keyboard.
    func leave(_ goals: some Sequence<String>) {
        switch page {
        case .goal(let id), .task(let id, _): if goals.contains(id) { page = .desk }
        default: break
        }
    }

    /// A plan the user waits for on its page is a question once it is whole. While they write something there, or are
    /// about to, the page stays, or their ↩ would start the plan unseen.
    func arrive(_ needs: [OverviewNeed], done: (OverviewNeed) -> Bool) {
        for case .goal(let tree, .plan) in needs where page == .goal(tree.id) {
            let need = OverviewNeed.goal(tree, .plan), said = drafts[tree.id]?.said ?? Said()
            if !done(need), !isTyping, said.isBlank { put(need) }
        }
    }

    /// Which of `needs` is open: the one chosen, or the next that is neither put off nor answered (`done`).
    /// With none it's nil.
    func stop(in needs: [OverviewNeed], done: (OverviewNeed) -> Bool) -> Int? {
        if let chosen, let at = needs.firstIndex(where: { $0.id == chosen }), !isPast(needs[at], done) { return at }
        let open = needs.indices.filter { !isPast(needs[$0], done) }
        return open.first { $0 >= at } ?? open.first
    }
    private func isPast(_ need: OverviewNeed, _ done: (OverviewNeed) -> Bool) -> Bool {
        putOff.contains(need.question) || done(need)
    }
    /// Keeps the question open while others come before it in the list.
    func hold(_ need: OverviewNeed, at index: Int) {
        if chosen != need.id { chosen = need.id }
        at = index
    }
    /// Leaves a question for later: the next one comes up, and it stays in the list.
    func putOff(_ need: OverviewNeed) { putOff.insert(need.question) }
}

/// Agents Overview's page as a view that fills the room it's given and asks for none. While it has the keyboard, ↩
/// gives the main answer of what is open and Esc goes back to the list.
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
