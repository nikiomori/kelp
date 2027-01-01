import Core
import DesignKit
import KelpKit
import SwiftUI

/// What is in the message field's box: what goes with the words over them, the words, and the chat's settings at their
/// end. It is the same under a chat and on the page of an empty workspace, where the agent's logo leads the words.
struct ChatWriting: View {
    let model: ChatModel, field: ChatField.Handle, picker: ChatPicker

    var body: some View {
        let starts = model.beginning != nil, lead = starts ? Self.logo + Metrics.gapWide : 0
        VStack(alignment: .leading, spacing: starts ? Metrics.gapWide : Metrics.lineGap) {
            if isTold {   // on the page, in line with the logo
                VStack(alignment: .leading, spacing: Metrics.gapWide) { told }
                    .padding(.top, starts ? 0 : Metrics.inset)
                    .padding(.horizontal, starts ? -Metrics.gapWide : Metrics.gap)
            }
            ChatFieldLine(
                says: (ChatField.width(of: model.fieldSays) ?? 0) + lead,
                typed: ChatField.width(of: model.draft.text).map { $0 + lead }
            ) {
                HStack(alignment: .top, spacing: Metrics.gapWide) {
                    if starts, let icon = model.app.catalog.icon(model.session?.agent, size: Self.logo) {
                        Image(nsImage: icon).resizable().frame(width: Self.logo, height: Self.logo)
                            .accessibilityHidden(true)
                    }
                    ChatField(model: model, handle: field, picker: picker, placeholder: model.fieldSays)
                }
                settings
                if showsWhen { atRest }
            }
            .padding(.leading, starts ? 0 : Metrics.chatGap)
            .padding([.vertical, .trailing], starts ? 0 : Metrics.gap)
        }
    }
    private static var logo: CGFloat { ChatText.of(Metrics.appIcon) }

    /// Whether something stands over the words.
    private var isTold: Bool {
        model.asks != nil || !model.comments.isEmpty || !model.draft.files.isEmpty || model.misspelt != nil
            || model.reopening != nil
    }
    @ViewBuilder private var told: some View {
        if let asks = model.asks, let session = model.session {
            // In a low pane a long command and the lines of a change give way first, so the buttons under them stay in
            // sight. What is still too long scrolls, so the field is always there.
            ViewThatFits(in: .vertical) {
                ForEach([2, 3, 6], id: \.self) { part in
                    AskCard(model: model, session: session, kind: asks, part: part)
                        .fixedSize(horizontal: false, vertical: true)   // or a long answer is pressed to one line
                }
                ScrollView { AskCard(model: model, session: session, kind: asks, part: 6) }
            }
        }
        if !model.comments.isEmpty || !model.draft.files.isEmpty {
            @Bindable var model = model
            HStack(spacing: Metrics.gapWide) {
                if !model.comments.isEmpty { ChatComments(model: model) }
                if !model.draft.files.isEmpty { ChatFiles(files: $model.draft.files, model: model, field: field) }
            }
            .padding(.horizontal, Metrics.gapWide)
        }
        if let missing = model.missing(model.draft) {
            Text(verbatim: missing)
                .font(.chat(TextSize.body)).foregroundStyle(.secondary).padding(.horizontal, Metrics.gapWide)
        }
        if let wrong = model.misspelt {
            Text("No command `/\(wrong.name)`. Did you mean `/\(wrong.meant)`? ↩ again sends it as text.")
                .font(.chat(TextSize.body)).foregroundStyle(.secondary).padding(.horizontal, Metrics.gapWide)
        }
        if let reopening = model.reopening {
            Text(verbatim: reopening)
                .font(.chat(TextSize.body)).foregroundStyle(.secondary).padding(.horizontal, Metrics.gapWide)
        }
    }

    /// The + and Send, with the chat's settings between them, on two lines in a pane too narrow for one. When a message
    /// is sent stands in the settings' place where they have one line too, so the first letter changes no height.
    @ViewBuilder private var settings: some View {
        if let setup {
            let settings = ChatSetupLine(model: model, setup: setup)
            ViewThatFits(in: .horizontal) {
                if showsWhen {
                    ZStack(alignment: .trailing) {
                        atRest
                        line { ChatSetupLine(model: model, setup: setup, when: when) }
                    }
                }
                line { settings }
                settings.stacked(attach, HStack(spacing: Metrics.inset) { end })
            }
        } else {
            line { if showsWhen { when } }
        }
    }
    /// As wide as the settings on one line, with nothing to see.
    private var atRest: some View {
        HStack(spacing: Metrics.inset) {
            line { if let setup { ChatSetupLine(model: model, setup: setup, isMeasure: true) } }
            if !stops { time }
        }
        .hidden()
    }
    /// What the chat runs with. nil until any of it is known.
    private var setup: ChatSetup? { model.setup == ChatSetup() ? nil : model.setup }

    private func line(@ViewBuilder _ settings: () -> some View) -> some View {
        HStack(spacing: Metrics.inset) {
            if model.takesFiles {
                attach.padding(.trailing, -Metrics.gapTight)   // its sign, not its square, stands as far as the rest
            }
            settings()
            end
        }
    }
    /// Beside the button that would end the turn stands how long it goes on.
    @ViewBuilder private var end: some View {
        if stops { time }
        HStack(spacing: Metrics.iconGap) {
            VoiceButtons(model: model, voice: model.voice)
            button
        }
    }
    /// After the first minute, without the time the agent waited for an answer.
    @ViewBuilder private var time: some View {
        if let since = model.workedSince {
            TimelineView(.periodic(from: since, by: 60)) {
                let worked = $0.date.timeIntervalSince(since)
                if worked.rounded() >= 60 {
                    Text(verbatim: ChatAnswer.minutes(worked))
                        .font(.chat(TextSize.body).monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                }
            }
        }
    }

    /// What is typed waits for the turn's end, unless ⌘↩ sends it. ⇧⇥ shows the mode it goes to instead.
    private var showsWhen: Bool {
        model.holdsMessages && model.asks == nil && !model.draft.isEmpty && !model.showsMode
    }
    private var when: Text {
        Text(
            "↩ after this turn  ⌘↩ now", comment: "Under a message typed while the agent works: when each key sends it"
        )
        .font(.chat(TextSize.caption)).foregroundStyle(.secondary)
    }

    private var attach: some View {
        Button {
            field.focus()   // this one's, not a message's being changed
            field.attach?()
        } label: {
            Image(systemName: "plus")
        }
        .buttonStyle(IconButtonStyle(String(localized: "Insert File…"))).control(of: model)
    }

    private var stops: Bool { model.working && model.draft.isEmpty && !model.isBot }
    /// Sends, or stops the agent while it works and nothing is typed. Stop and words ready to go are never fainter.
    private var button: some View {
        let empty = model.sendsEdit || model.draft.isEmpty && model.comments.isEmpty
        return Button {
            if stops { Task { if let back = await model.stop() { field.putBack(back, model) } } } else { field.send() }
        } label: {
            Image(systemName: stops ? "stop.fill" : "arrow.up")
        }
        .buttonStyle(SendButtonStyle(isQuiet: stops && model.isOther))
        .help(stops ? String(localized: "Stop") : String(localized: "Send"))
        .accessibilityLabel(stops ? String(localized: "Stop") : String(localized: "Send"))
        .disabled(!stops && empty)
        .control(of: model, !stops && empty)
    }
}

/// The button at the field's end: full ink once there is something to send. Stop in a chat you aren't in is quiet: its
/// sign alone is in full ink.
private struct SendButtonStyle: ButtonStyle {
    var isQuiet = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous)
        let isFull = enabled && !isQuiet
        return configuration.label.font(.symbol(Metrics.iconPoint))
            .foregroundStyle(
                Color(nsColor: isFull ? .windowBackgroundColor : isQuiet ? .labelColor : .secondaryLabelColor)
            )
            .frame(width: Metrics.sendButton, height: Metrics.sendButton)
            .background(Color(nsColor: isFull ? .labelColor : .fillSelected), in: shape)
            .contentShape(shape)
            .pressDip(configuration.isPressed)
    }
}
