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

    /// What triggers a new read: the file grew, or the daemon came back.
    private struct Change: Equatable { var version: String?, connections: Int }
    /// Whether the conversation is scrolled up from its end, its height, and the height it shows in.
    private struct Place: Equatable { var away: Bool, height: CGFloat, pane: CGFloat }
    @State private var slow = false
    @State private var reading = false   // more of the start
    @State private var away = false   // scrolled up from the end
    @State private var places = ChatPlaces()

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
        .task(
            id: Change(
                version: model.app.latest(ConversationEvent.self, model.id)?.version,
                connections: model.app.connections)
        ) {
            if model.loaded { return await model.refresh() }
            await whileSlow({ slow = true }, during: { await model.refresh() })
            slow = false
        }
        // Asked before the first "/", which would else wait for it.
        .task { if model.canTune { _ = await model.offers() } }
        .task(id: model.card) { await model.arm(model.card?.question) }
        .task(id: model.wanted?.id) { await model.readChange() }
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { model.height = $0 }
        .environment(
            \.openURL,
            OpenURLAction { url in
                model.open(url)
                return .handled
            })
    }

    /// What floats over the conversation, at the right edge of its words.
    private func over(_ place: ChatPlacing) -> some View {
        GeometryReader { room in
            ChatCorner(app: model.app, session: model.id, room: room.size).inColumn(of: place, .trailing)
                .frame(maxHeight: .infinity, alignment: .bottom)
            if let aside = model.aside {
                ChatAsideCard(model: model, aside: aside, field: field, room: room.size.height / 2)
                    .padding(.bottom, TextSize.of(Metrics.row) + 2 * Metrics.gapWide)   // over “Latest”
                    .inColumn(of: place, .trailing).frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
    }

    @ViewBuilder private func content(_ place: ChatPlacing) -> some View {
        if !model.asksFirst,
            !model.turns.isEmpty || !model.sent.isEmpty || model.asks != nil || model.neverSent
        {
            conversation(place)
        } else if let ended = model.ended {
            EmptyState(
                String(localized: "\(model.app.catalog.name(model.session?.agent)) ended with an error."),
                symbol: "exclamationmark.triangle"
            ) {
                if !ended.isEmpty { Text(verbatim: ended).textSelection(.enabled) }
            } actions: {
                Button(String(localized: "Show Terminal")) { model.showTerminal() }
            }
        } else if let failed = model.failed {
            EmptyState(String(localized: "Can’t Read This Conversation"), symbol: "exclamationmark.triangle") {
                Text(failed)
            } actions: {
                Button(String(localized: "Try Again")) { Task { await model.load() } }
                if !model.isBot { Button(String(localized: "Show Terminal")) { model.showTerminal() } }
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
                Button(String(localized: "Show Terminal")) { model.showTerminal() }
            }
        } else if model.unreadable {
            EmptyState(String(localized: "Kelp can’t read this conversation."), symbol: "text.bubble") {
                Text("The agent is still running in its terminal.")
            } actions: {
                Button(String(localized: "Show Terminal")) { model.showTerminal() }
            }
        } else if model.loaded, !model.working {
            Text("What should \(model.app.catalog.name(model.session?.agent)) do?")
                .font(.ui(TextSize.heading, weight: .medium)).offset(y: -Metrics.emptyLift)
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

    private func conversation(_ place: ChatPlacing) -> some View {
        let answers = model.answers, stopped = model.stopped, edits = model.editable(answers)
        let items = ChatItem.all(
            stopped.map { model.turns(without: $0) } ?? model.turns, answers, open: model.unfolded)
        let folded = Set(items.compactMap { if case .fold(let fold) = $0 { fold.id } else { nil } })
        let prompts = model.marked, versions = model.versions, last = model.turns.last?.id
        let edited = model.editing.flatMap { edit in items.firstIndex { $0.id == edit.turn } } ?? items.endIndex
        return GeometryReader { pane in
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: Metrics.chatGap) {
                        if model.conversation?.more == true { earlier(scroll).frame(width: place.column) }
                        ForEach(ChatPart.all(items)) { part in
                            ChatPartView(
                                part: part, model: model, code: model.app.themes.codeInk, place: place,
                                page: last.map { part.fold?.has($0) == true } == true ? model.pageNow : nil
                            ) { turn, index in
                                if turn.id == model.editing?.turn, let edit = model.editing {
                                    ChatEditBox(model: model, edit: edit).id(turn.id).zIndex(1)
                                    if index + 1 < items.count { ChatLeaves() }
                                } else {
                                    TurnView(
                                        turn: turn, model: model, code: model.app.themes.codeInk,
                                        page: turn.id == last ? model.pageNow : nil,
                                        answer: answers[turn.id]?.timed(!folded.contains(ChatFold.id(of: turn.id))),
                                        needle: model.found.needle, place: edits[turn.id],
                                        isWork: part.fold?.has(turn.id) == true
                                    ).equatable().id(turn.id)
                                        .background { if turn.role == .user { self.place(of: turn.id) } }
                                    ForEach(versions[turn.id] ?? [], id: \.conversation) {
                                        ChatVersionLine(version: $0, model: model)
                                    }
                                }
                            }
                            .opacity(part.start > edited ? InkShade.other.rawValue : 1)
                            .zIndex(part.start <= edited && edited < part.start + part.items.count ? 1 : 0)
                        }
                        Group { now(stopped) }.frame(width: place.column, alignment: .leading)
                    }
                    .padding(.leading, place.lead)
                    .padding(.top, Metrics.pageTop).padding(.bottom, Metrics.pageInset)
                    // A short chat starts at the top, as in the terminal; a long one opens at its end.
                    .frame(maxWidth: .infinity, minHeight: pane.size.height, alignment: .topLeading)
                    .background {
                        GeometryReader { place in
                            let below = place.frame(in: .scrollView).maxY - pane.size.height
                            let now = Place(
                                away: below > Metrics.pageInset, height: place.size.height, pane: pane.size.height)
                            Color.clear.onChange(of: now, initial: true) { before, now in
                                // Not scrolled by hand: more was said, or a question took room. The end stays in sight,
                                // asked for once it is laid out: until then the view says it is there already.
                                if !away, !model.holds, now.height != before.height || now.pane != before.pane {
                                    if now.pane != before.pane {
                                        Task { scroll.scrollTo(Self.end, anchor: .bottom) }
                                    }
                                    return
                                }
                                if !now.away {
                                    model.leftPages = [:]
                                } else if !away {
                                    model.leftPages = model.drawnPages
                                }
                                away = now.away
                                if !away { model.holds = false }
                            }
                        }
                    }
                    .id(Self.end)
                }
                .defaultScrollAnchor(model.holds ? .top : .bottom)
                .overlay(alignment: .bottom) {
                    if away {
                        LatestPill { scroll.scrollTo(Self.end, anchor: .bottom) }
                            .padding(.bottom, Metrics.gapWide).inColumn(of: place, .center).transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: Motion.duration(Motion.fast)), value: away)
                .overlay(alignment: .trailing) {
                    if !prompts.isEmpty {
                        ChatMarks(
                            prompts: prompts, turns: model.turns, now: places.now(prompts.map(\.id), atEnd: !away)
                        ) { go(to: $0, scroll) }
                        .frame(width: Metrics.chatInset * 2 + Metrics.cardWidth)
                        .padding(.vertical, Metrics.pageInset).padding(.trailing, Self.edge)
                    }
                }
                .onChange(of: model.goes) { _, step in
                    guard let step else { return }
                    model.goes = nil
                    go(to: places.next(prompts.map(\.id), by: step), scroll)
                }
                .onChange(of: model.seeks) { _, turn in
                    guard let turn else { return }
                    model.seeks = nil
                    // Work that is folded has its agents under the message it was done for.
                    let part = ChatPart.all(ChatItem.all(model.turns, model.answers)).first {
                        $0.fold?.hides(turn) == true
                    }
                    go(to: part?.id ?? turn, scroll)
                }
                .onChange(of: model.found.steps) {
                    if let spot = model.found.spot { scroll.scrollTo(spot, anchor: .center) }
                }
            }
        }
    }

    /// Under what is on record: a turn that failed, messages on their way, why the agent ended, and what it does now.
    @ViewBuilder private func now(_ stopped: String?) -> some View {
        if let stopped, let session = model.session {
            ChatStopped(model: model, reason: stopped, session: session)
        }
        ForEach(Array(model.sent.enumerated()), id: \.offset) {
            PromptBand(text: $1, model: model).opacity(InkShade.line.rawValue)
        }
        if let ended = model.ended, !ended.isEmpty, let session = model.session {   // the bar says that it ended
            ChatStopped(model: model, reason: ended, session: session)
        }
        let saying = model.saying
        ForEach(Array(saying.enumerated()), id: \.offset) {
            SayingText(text: $1, model: model, open: $0 == saying.count - 1)
                .padding(.horizontal, Metrics.chatGap)
        }
        if model.asks == nil, model.working {
            ChatLive(model: model).padding(.horizontal, Metrics.chatGap)
        }
    }

    /// The marks stand clear of a scroll bar that always shows.
    private static var edge: CGFloat {
        let style = NSScroller.preferredScrollerStyle
        return Metrics.gap + (style == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: style) : 0)
    }

    /// Follows where a message stands while the page scrolls.
    private func place(of turn: String) -> some View {
        GeometryReader { spot in
            Color.clear.onChange(of: ChatPlaces.place(spot.frame(in: .scrollView).minY), initial: true) {
                places.places[turn] = $1
            }
        }
    }

    /// Goes to a message, or to the chat's end without one.
    private func go(to turn: String?, _ scroll: ScrollViewProxy) {
        model.holds = turn != nil
        withAnimation(.easeOut(duration: Motion.duration(Motion.fast))) {
            if let turn { scroll.scrollTo(turn, anchor: .top) } else { scroll.scrollTo(Self.end, anchor: .bottom) }
        }
    }

    /// The conversation's start isn't read yet: scrolling up to here reads more, and what was at the top stays there.
    private func earlier(_ scroll: ScrollViewProxy) -> some View {
        Button(String(localized: "Show Earlier")) { showEarlier(scroll) }
            .buttonStyle(PointerButtonStyle(flush: true)).font(.ui(TextSize.row)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .background {
                GeometryReader { place in
                    let seen = place.frame(in: .scrollView).maxY > 0
                    Color.clear.onChange(of: seen) { _, seen in if seen { showEarlier(scroll) } }
                }
            }
    }

    private func showEarlier(_ scroll: ScrollViewProxy) {
        guard !reading else { return }
        reading = true
        let first = model.turns.first?.id
        Task {
            defer { reading = false }
            await model.loadEarlier()
            if let first { scroll.scrollTo(first, anchor: .top) }
        }
    }
}

/// Over the foot of a conversation scrolled up: back to its end.
private struct LatestPill: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: Metrics.gapTight) {
                Image(systemName: "arrow.down").font(.symbol(Metrics.iconSmall))
                Text("Latest").font(.ui(TextSize.row, weight: .medium))
            }
            .padding(.horizontal, Metrics.inset).frame(height: TextSize.of(Metrics.row))
            .floatingCard(radius: TextSize.of(Metrics.row) / 2)
        }
        .buttonStyle(PointerButtonStyle(flush: true))
    }
}
