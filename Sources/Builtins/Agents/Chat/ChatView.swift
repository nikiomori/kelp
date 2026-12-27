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
        VStack(spacing: 0) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    GeometryReader { room in
                        ChatCorner(app: model.app, session: model.id, room: room.size)
                        if let aside = model.aside {
                            ChatAsideCard(model: model, aside: aside, field: field, room: room.size.height / 2)
                                .padding(.horizontal, Metrics.chatInset)
                                .padding(.bottom, TextSize.of(Metrics.row) + 2 * Metrics.gapWide)   // over “Latest”
                                .frame(maxWidth: Self.column + 2 * Metrics.chatInset, alignment: .trailing)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        }
                    }
                }
            if model.session?.status != .exited {
                ChatFoot(model: model, field: field)
                    .frame(maxWidth: Self.column + 2 * Metrics.chatInset)
                    .layoutPriority(1)   // a long question takes the room of the talk over it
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

    @ViewBuilder private var content: some View {
        if !model.asksFirst,
            !model.turns.isEmpty || !model.sent.isEmpty || model.asks != nil || model.neverSent
        {
            conversation
        } else if let failed = model.failed {
            EmptyState(String(localized: "Can’t Read This Conversation"), symbol: "exclamationmark.triangle") {
                Text(failed)
            } actions: {
                Button(String(localized: "Try Again")) { Task { await model.load() } }
                if !model.isBot { Button(String(localized: "Show Terminal")) { model.showTerminal() } }
            }
        } else if model.asksFirst {
            EmptyState(
                String(localized: "\(model.app.catalog.name(model.session?.agent)) asks something before it starts."),
                symbol: "questionmark.bubble"
            ) {
                Text("Answer it in the terminal.")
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
                ChatLive(model: model)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: Self.column, alignment: .leading).padding(Metrics.chatInset)
        } else if slow {
            LoadingLine(String(localized: "Reading the conversation…")).offset(y: -Metrics.emptyLift)
        }
    }

    private var conversation: some View {
        let answers = model.answers, stopped = model.stopped, edits = model.editable(answers)
        let items = ChatItem.all(stopped.map { model.turns(without: $0) } ?? model.turns, answers)
        let folded = Set(items.compactMap { if case .fold(let fold) = $0 { fold.id } else { nil } })
        let prompts = model.marked, versions = model.versions
        let edited = model.editing.flatMap { edit in items.firstIndex { $0.id == edit.turn } } ?? items.endIndex
        let pale = edited < items.endIndex ? InkShade.other.rawValue : 1
        return GeometryReader { pane in
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: Metrics.chatGap) {
                        if model.conversation?.more == true { earlier(scroll) }
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            switch item {
                            case .turn(let turn) where turn.id == model.editing?.turn:
                                if let edit = model.editing {
                                    ChatEditBox(model: model, edit: edit).id(turn.id).zIndex(1)
                                    if index + 1 < items.count { ChatLeaves() }
                                }
                            case .turn(let turn):
                                TurnView(
                                    turn: turn, model: model, code: model.app.themes.codeInk,
                                    page: turn.id == model.turns.last?.id ? model.pageNow : nil,
                                    answer: answers[turn.id]?.timed(!folded.contains(ChatFold.id(of: turn.id))),
                                    needle: model.found.needle, place: edits[turn.id]
                                ).equatable().id(turn.id)
                                    .background { if turn.role == .user { place(of: turn.id) } }
                                    .opacity(index > edited ? pale : 1)
                                    .padding(.bottom, keepsRoom(edits, items, index) ? ChatEditRow.room : 0)
                                    .zIndex(edits[turn.id] == nil ? 0 : 1)   // Edit lies over what is under it
                                ForEach(versions[turn.id] ?? [], id: \.conversation) {
                                    ChatVersionLine(version: $0, model: model)
                                }
                            case .fold(let fold):
                                ChatFoldView(
                                    fold: fold, model: model, code: model.app.themes.codeInk,
                                    needle: model.found.needle
                                ).opacity(index > edited ? pale : 1)
                            }
                        }
                        if let stopped, let session = model.session {
                            ChatStopped(model: model, reason: stopped, session: session)
                        }
                        ForEach(Array(model.sent.enumerated()), id: \.offset) {
                            PromptBand(text: $1, model: model).opacity(InkShade.line.rawValue)
                        }
                        let saying = model.saying
                        ForEach(Array(saying.enumerated()), id: \.offset) {
                            SayingText(text: $1, model: model, open: $0 == saying.count - 1)
                        }
                        if model.asks == nil, model.working { ChatLive(model: model) }
                    }
                    .frame(maxWidth: Self.column, alignment: .leading)
                    .padding(.horizontal, Metrics.chatInset).padding(.vertical, Metrics.pageInset)
                    // A short chat starts at the top, as in the terminal; a long one opens at its end.
                    .frame(maxWidth: .infinity, minHeight: pane.size.height, alignment: .top)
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
                            .padding(.bottom, Metrics.gapWide).transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: Motion.duration(Motion.fast)), value: away)
                .overlay(alignment: .trailing) {
                    if !prompts.isEmpty {
                        ChatMarks(
                            prompts: prompts, turns: model.turns, now: places.now(prompts.map(\.id), atEnd: !away)
                        ) { go(to: $0, scroll) }
                        .frame(width: Metrics.chatInset + Metrics.cardWidth)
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
                    // Work that is folded has its agents under its line.
                    let place = ChatItem.all(model.turns, model.answers).first { $0.holds(turn) }
                    go(to: place?.id ?? turn, scroll)
                }
                .onChange(of: model.found.steps) {
                    if let spot = model.found.spot { scroll.scrollTo(spot, anchor: .center) }
                }
            }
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

    /// Whether what follows the message at `index` would lie under its Edit: anything but the line of finished work.
    private func keepsRoom(_ edits: [String: ChatEdit.Place], _ items: [ChatItem], _ index: Int) -> Bool {
        guard edits[items[index].id] != nil, index + 1 < items.count, case .turn = items[index + 1] else {
            return false
        }
        return true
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
