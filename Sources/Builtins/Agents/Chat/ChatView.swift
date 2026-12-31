import Core
import DesignKit
import KelpKit
import SwiftUI

/// A chat as Kelp draws it, over its agent's terminal: the conversation in one column over the field for the next
/// message, which also holds what the agent asks.
struct ChatView: View {
    @Bindable var model: ChatModel
    let watched: Watched
    let field: ChatField.Handle

    /// Whether the conversation is scrolled up from its end, its height, and the height it shows in.
    private struct Place: Equatable { var away: Bool, isCut: Bool, height: CGFloat, pane: CGFloat }
    /// Where the page goes: a message or a block, which it is drawn up to first.
    private struct Goal: Equatable { var id: AnyHashable, anchor = UnitPoint.top, slides = false }
    @State private var slow = false
    @State private var reading = false   // more of the start
    @State private var away = false   // scrolled up from the end
    @State private var places = ChatPlaces()
    @State private var drawn = ChatDrawn()
    @State private var goal: Goal?
    @State private var page = ChatScroll.Handle()

    /// The column of text, as wide as reads well.
    static let column: CGFloat = 720
    private static let end = "end"

    var body: some View {
        GeometryReader { pane in
            let place = ChatPlacing(pane.size.width)
            VStack(spacing: 0) {
                content(place).frame(maxWidth: .infinity, maxHeight: .infinity).overlay { over(place) }
                if model.session?.status != .exited {
                    ChatFoot(model: model, field: field).inColumn(of: place)
                        .layoutPriority(1)   // a long question takes the room of the talk over it
                }
            }
        }
        .background { ChatLanguages(model: model) }
        .background(Color(nsColor: model.app.themes.terminalBackground))
        .onAppear { watched.key = model.id }
        .onDisappear { watched.key = nil }
        .modifier(ReadsAsItGrows(model: model, slow: $slow))
        // Asked before the first "/", which would else wait for it.
        .task { if model.canTune { _ = await model.offers() } }
        .task(id: model.card) { await model.arm(model.card?.question) }
        .task(id: model.said) { await model.armAnew() }
        .task(id: model.awaited?.id) { await model.readChange() }
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { model.height = $0 }
        .modifier(OpensLinks(model: model, field: field))
    }

    /// What floats over the conversation, at the right edge of its words.
    private func over(_ place: ChatPlacing) -> some View {
        GeometryReader { room in
            ChatCorner(app: model.app, session: model.id, room: room.size).inColumn(of: place, .trailing)
                .frame(maxHeight: .infinity, alignment: .bottom)
            if let aside = model.aside {
                ChatAsideCard(model: model, aside: aside, field: field, room: room.size.height / 2)
                    .padding(.bottom, ChatText.of(Metrics.row) + 2 * Metrics.gapWide)   // over “Latest”
                    .inColumn(of: place, .trailing).frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
    }

    @ViewBuilder private func content(_ place: ChatPlacing) -> some View {
        if !model.asksFirst,
            !model.turns.isEmpty || !model.sent.isEmpty || model.asks != nil || model.neverSent
                || !model.newTasks.isEmpty
        {
            conversation(place)
        } else if let ended = model.ended {
            EmptyState(
                String(localized: "\(model.app.catalog.name(model.session?.agent)) ended with an error."),
                symbol: "exclamationmark.triangle"
            ) {
                if !ended.isEmpty { Text(verbatim: ended).textSelection(.enabled) }
            } actions: {
                Button(String(localized: "Show Terminal")) { model.showTerminal(true) }
            }
        } else if let failed = model.failed {
            EmptyState(String(localized: "Can’t Read This Conversation"), symbol: "exclamationmark.triangle") {
                Text(failed)
            } actions: {
                Button(String(localized: "Try Again")) { Task { await model.load() } }
                if !model.isBot { Button(String(localized: "Show Terminal")) { model.showTerminal(true) } }
            }
        } else if model.asksFirst {
            let name = model.app.catalog.name(model.session?.agent), signIn = model.conversation?.signIn == true
            EmptyState(
                signIn
                    ? String(localized: "\(name) isn’t signed in.")
                    : String(localized: "\(name) asks something before it starts."),
                symbol: signIn ? "person.crop.circle.badge.exclamationmark" : "questionmark.bubble"
            ) {
                Text(
                    signIn
                        ? String(localized: "Sign in, or choose a provider, in its terminal.")
                        : String(localized: "Answer it in the terminal."))
            } actions: {
                Button(String(localized: "Show Terminal")) { model.showTerminal(true) }
            }
        } else if model.unreadable {
            EmptyState(String(localized: "Kelp can’t read this conversation."), symbol: "text.bubble") {
                Text("The agent is still running in its terminal.")
            } actions: {
                Button(String(localized: "Show Terminal")) { model.showTerminal(true) }
            }
        } else if model.loaded, !model.working {
            Text("What should \(model.app.catalog.name(model.session?.agent)) do?")
                .font(.chat(TextSize.heading, weight: .medium)).offset(y: -Metrics.emptyLift)
        } else if model.working {
            VStack(alignment: .leading) {
                ChatLive(model: model).padding(.horizontal, Metrics.chatGap)
                Spacer(minLength: 0)
            }
            .inColumn(of: place).padding(.top, Metrics.pageInset)
        } else if slow {
            LoadingLine(String(localized: "Reading the conversation…")).offset(y: -Metrics.emptyLift)
        }
    }

    /// What the chat shows from top to bottom. The page draws the end of it (`ChatDrawn`).
    private var items: [ChatItem] {
        ChatItem.all(
            model.stopped.map { model.turns(without: $0) } ?? model.turns, model.answers, open: model.unfolded,
            asks: model.session?.status == .waiting)
    }

    private func conversation(_ place: ChatPlacing) -> some View {
        let answers = model.answers, stopped = model.stopped, edits = model.editable(answers)
        let items = self.items, range = drawn.range(in: items), isCut = range.upperBound < items.count
        let folded = Set(items.compactMap { if case .fold(let fold) = $0 { fold.id } else { nil } })
        let prompts = model.marked, versions = model.versions, last = model.turns.last?.id
        let edited = model.editing.flatMap { edit in items.firstIndex { $0.id == edit.turn } } ?? items.endIndex
        return GeometryReader { pane in
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: Metrics.chatGap) {
                        if range.lowerBound > 0 || model.conversation?.more == true {
                            Button(String(localized: "Show Earlier")) { showMore() }
                                .buttonStyle(PointerButtonStyle(flush: true)).font(.chat(TextSize.row))
                                .foregroundStyle(.secondary).frame(width: place.column)
                        }
                        ForEach(ChatPart.all(Array(items.prefix(range.upperBound)), from: range.lowerBound)) { part in
                            let fold = part.fold
                            ChatPartView(
                                part: part, model: model, code: model.app.themes.codeInk, place: place,
                                page: last.map { fold?.has($0) == true } == true ? model.pageNow : nil,
                                leaves: part.start == edited
                            ) { turn in
                                if turn.id == model.editing?.turn, let edit = model.editing {
                                    ChatEditBox(model: model, edit: edit, main: field).id(turn.id).zIndex(1)
                                    if turn.id != items.last?.id { ChatLeaves() }
                                } else {
                                    TurnView(
                                        turn: turn, model: model, code: model.app.themes.codeInk,
                                        page: turn.id == last ? model.pageNow : nil,
                                        isOpen: turn.id == last && model.working && model.session?.agent == "crush",
                                        answer: answers[turn.id]?.timed(!folded.contains(ChatFold.id(of: turn.id))),
                                        needle: model.found.needle, place: edits[turn.id],
                                        isWork: fold?.has(turn.id) == true
                                    ).equatable().id(turn.id)
                                        .background { if turn.role == .user { self.place(of: turn.id) } }
                                    ForEach(versions[turn.id] ?? [], id: \.conversation) {
                                        ChatVersionLine(version: $0, model: model)
                                    }
                                }
                            }
                            .opacity(part.start > edited ? InkShade.other.rawValue : 1)
                            .zIndex(part.items.contains { $0.id == model.editing?.turn } ? 1 : 0)
                        }
                        if !isCut {
                            ChatEnd(model: model, stopped: stopped).frame(width: place.column, alignment: .leading)
                        }
                    }
                    .padding(.leading, place.lead)
                    .padding(.top, Metrics.pageTop).padding(.bottom, Metrics.pageInset)
                    .background { ChatBehind(field: field, toEnd: isCut ? { go(to: nil, slides: false) } : nil) }
                    // A short chat starts at the top, as in the terminal; a long one opens at its end.
                    .frame(maxWidth: .infinity, minHeight: pane.size.height, alignment: .topLeading)
                    .background {
                        GeometryReader { place in
                            let frame = place.frame(in: .scrollView)
                            let now = Place(
                                away: isCut || frame.maxY - pane.size.height > Metrics.pageInset, isCut: isCut,
                                height: frame.height, pane: pane.size.height)
                            Color.clear.onChange(of: now, initial: true) { stands($1, before: $0) }
                        }
                    }
                    .background { ChatScroll(handle: page, away: away) { showMore(under: $0, $1) } }
                    .id(Self.end)
                }
                .defaultScrollAnchor(model.holds || away || model.isUnfolding ? .top : .bottom)
                .overlay(alignment: .bottom) {
                    LatestPill(isShown: away) { go(to: nil, slides: false) }
                        .padding(.bottom, Metrics.gapWide).inColumn(of: place, .center)
                }
                .overlay(alignment: .trailing) {
                    if !prompts.isEmpty {
                        ChatMarks(prompts: prompts, turns: model.turns, places: places, atEnd: !away) { go(to: $0) }
                            .frame(width: Metrics.chatInset * 2 + Metrics.cardWidth)
                            .padding(.vertical, Metrics.pageInset).padding(.trailing, ChatMarks.edge)
                    }
                }
                .onChange(of: items.count, initial: true) {
                    drawn.keep(items, atEnd: !away && !model.holds && page.inUse == nil)
                }
                .onChange(of: [range.lowerBound, items.count - range.upperBound], initial: true) {
                    model.awaits(drawn.ahead(in: items))
                    places.leaves(items, but: range)
                }
                .onChange(of: away, initial: true) { model.endInSight = !$1 }
                .onChange(of: model.isInPage) { if !$1, !away, !model.holds { follows() } }
                .onChange(of: model.app.given.times[model.id]) { if away || model.holds { go(to: nil) } }
                .onChange(of: model.goes) { _, step in
                    guard let step else { return }
                    model.goes = nil
                    go(to: places.next(prompts.map(\.id), by: step))
                }
                .onChange(of: model.seeks) { _, turn in
                    guard let turn else { return }
                    model.seeks = nil
                    // Work that is folded has its agents under the message it was done for.
                    let part = ChatPart.all(ChatItem.all(model.turns, answers)).first { $0.fold?.hides(turn) == true }
                    go(to: part?.id ?? turn)
                }
                .onChange(of: model.found.steps) {
                    guard let spot = model.found.spot else { return }
                    reach(spot.turn)
                    send(to: Goal(id: spot, anchor: .center))
                }
                .onChange(of: goal) { if let goal = $1 { move(to: goal, scroll) } }
            }
        }
    }

    private func stands(_ now: Place, before: Place) {
        let changes = now.height != before.height || now.pane != before.pane
        // More is said in the very moment the user is back at the end: `now` has both.
        if changes, away, !before.isCut, page.isAtEnd {
            isBack()
            return page.stays(atEnd: !model.holds)
        }
        // Not scrolled by hand: more was said, or a question took room. The end stays in sight.
        if changes, !away, !now.isCut, !model.holds, !page.leaves { return page.stays(atEnd: true) }
        // What they read further up stays where it is.
        if changes { page.stays() }
        // What opens at the end grows bit by bit: at its first step the end is still in sight.
        if !now.away, model.isUnfolding, now.height > before.height { return }
        if !now.away { return isBack() }
        if !away { model.keepPages() }
        away = true
    }

    /// The user is at the chat's end again, which is followed from now on. Not while they are in a page they see there.
    private func isBack() {
        if !model.isInPage || page.inUse.map({ $0.visibleRect.intersection($0.bounds).height > 0 }) != true {
            (model.leftPages, model.holds) = ([:], false)
        }
        away = false
    }

    /// The user left a page at the chat's end, which may have moved down a little meanwhile.
    private func follows() {
        model.leftPages = [:]
        page.stays(atEnd: true)
    }

    /// Follows where a message stands while the page scrolls.
    private func place(of turn: String) -> some View {
        GeometryReader { spot in
            Color.clear.onChange(of: ChatPlaces.place(spot.frame(in: .scrollView).minY), initial: true) {
                places.put(turn, $1)
            }
        }
    }

    /// Goes to a message, or to the chat's end without one.
    private func go(to turn: String?, slides: Bool = true) {
        model.holds = turn != nil
        // What had to be drawn first is far: that would rush by.
        let wasDrawn = (turn ?? items.last?.id).map { reach($0) } != false
        send(to: Goal(id: turn ?? Self.end, anchor: turn == nil ? .bottom : .top, slides: slides && wasDrawn))
    }

    /// Draws a message, and what is around it. What is far from there goes, unless the user is at work in it.
    @discardableResult private func reach(_ turn: String) -> Bool {
        drawn.reach(turn, in: items, keeps: page.inUse != nil)
    }

    private func send(to goal: Goal) {
        self.goal = goal
        page.goes { self.goal = Goal(id: goal.id, anchor: goal.anchor) }
    }

    /// What it goes to is drawn by now.
    private func move(to goal: Goal, _ scroll: ScrollViewProxy) {
        self.goal = nil
        // In an animation of no time the page would slide all the same.
        withAnimation(goal.slides && !Motion.reduced ? .easeOut(duration: Motion.fast) : nil) {
            scroll.scrollTo(goal.id, anchor: goal.anchor)
        }
    }

    /// Draws more over what is drawn, or under a message far above that was gone to. The conversation's start is read
    /// first when all that was read is drawn.
    private func showMore(under: Bool = false, _ part: CGFloat = 0) {
        guard !under || drawn.isCut else { return }
        guard !under, drawn.start(in: items) == 0 else { return drawn.grow(items, down: under, by: part) }
        guard !reading, model.canLoadEarlier else { return }
        reading = true
        Task {
            defer { reading = false }
            await model.loadEarlier()
            drawn.grow(items)
        }
    }
}

/// Under what is on record: a turn that failed, messages on their way, and what the agent does now. A view of its own,
/// so each of the agent's words draws this again and not the whole chat.
private struct ChatEnd: View {
    let model: ChatModel, stopped: String?

    var body: some View {
        if let stopped, let session = model.session {
            ChatStopped(model: model, reason: stopped, session: session)
        }
        ForEach(Array(model.sent.enumerated()), id: \.offset) {
            PromptBand(text: $1, model: model).opacity(InkShade.line.rawValue)
            if $0 == 0 {   // where it stays once the message is read
                ForEach(model.versions[""] ?? [], id: \.conversation) { ChatVersionLine(version: $0, model: model) }
            }
        }
        if let ended = model.ended, !ended.isEmpty, let session = model.session {   // the bar says that it ended
            ChatStopped(model: model, reason: ended, session: session)
        }
        let saying = model.saying
        let thought = model.thinking.flatMap { $0.seconds == nil ? nil : $0 }
        let place = thought.map { max(0, saying.count - $0.before) }
        ForEach(Array(saying.enumerated()), id: \.offset) { index, text in
            VStack(alignment: .leading, spacing: Metrics.gapWide) {   // as `TurnView` has them once it is read
                if let thought, index == place { ChatThought(thought, model) }
                SayingText(text: text, model: model, open: index == saying.count - 1)
            }
            .padding(.horizontal, Metrics.chatGap)
        }
        if let thought, place == saying.count { ChatThought(thought, model).padding(.horizontal, Metrics.chatGap) }
        if model.showsWork {
            ChatLive(model: model).padding(.horizontal, Metrics.chatGap)
        } else if model.startsSoon {
            Color.clear.frame(height: ChatLive.height)
        }
        let new = model.newTasks
        ForEach(new) { tree in
            ChatNewTasks(app: model.app, tree: tree, isLast: tree.id == new.last?.id)
                .padding(.horizontal, Metrics.chatGap)
        }
        .onChange(of: new.last.map { "\($0.id) \($0.revision)" }, initial: true) { model.tasksCame = Date() }
    }
}

/// Reads the conversation, and again when its file grew or the daemon came back; as the agent comes to rest, also what
/// can be undone. The chat's view would be drawn again at each word the agent says if it followed them itself.
private struct ReadsAsItGrows: ViewModifier {
    let model: ChatModel
    @Binding var slow: Bool
    private struct Change: Equatable { var version: String?, connections: Int, isThrough: Bool }
    /// A turn may begin and end before the page is drawn again: then only `turnAt` tells of it.
    private struct Rest: Equatable { var connections: Int, isAtWork: Bool?, turnAt: Date?, putBack: Int }

    func body(content: Content) -> some View {
        content.task(
            id: Change(
                version: model.app.latest(ConversationEvent.self, model.id)?.version,
                connections: model.app.connections, isThrough: model.isThrough)
        ) {
            if model.loaded { return await model.follow() }
            await whileSlow({ slow = true }, during: { await model.refresh() })
            slow = false
        }
        .task(
            id: Rest(
                connections: model.app.connections, isAtWork: model.session?.status.isAtWork,
                turnAt: model.session?.turnAt, putBack: model.app.turnsPutBack)
        ) { await model.readTurns() }
    }
}
