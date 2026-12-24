// The browser's Add (⌘J): a question about the page, a page or a note beside it, and those there are already.
import AppKit
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// The card under Add: a question for an agent about the page, and what else can stand beside it.
struct AddView: View {
    enum Choice {
        /// Words for a chat, and whether it gets the page itself.
        case ask(String, AskChoices.Target, uses: Bool)
        case page, newNote
        /// A chat or a note there is, by its address.
        case show(String)
    }
    /// The page in front: the site an agent would get with it, if it can be given, and the chat that has it.
    struct About { let gives: String?, had: String? }
    let choices: AskChoices, notes: [PlaceNotes.Note], about: About?, app: AppModel
    let onPick: (Choice) -> Void
    @State private var words = ""
    @State private var target: AskChoices.Target?
    @State private var uses = false
    @FocusState private var typing: Bool

    init(
        _ words: String, choices: AskChoices, notes: [PlaceNotes.Note], about: About?, app: AppModel,
        onPick: @escaping (Choice) -> Void
    ) {
        (self.choices, self.notes, self.about, self.app, self.onPick) = (choices, notes, about, app, onPick)
        _words = State(initialValue: words)
        _target = State(initialValue: choices.first)
        _uses = State(initialValue: about?.had.map { "chat:" + $0 == choices.first?.id } ?? false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            if about != nil {
                question
                Divider()
            }
            VStack(alignment: .leading, spacing: 0) {
                row("rectangle.split.2x1", String(localized: "Page Beside This One")) { onPick(.page) }
                row("note.text.badge.plus", String(localized: "New Note")) { onPick(.newNote) }
            }
            if !recent.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    Text("Recent").font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                        .padding(.horizontal, Metrics.gapWide).padding(.bottom, Metrics.gapTight)
                    ForEach(recent, id: \.uri) { item in
                        AddRow(icon: item.icon, name: item.name, detail: item.detail) { onPick(.show(item.uri)) }
                    }
                }
            }
        }
        .padding(Metrics.popoverInset)
        .frame(width: Metrics.codeCardWidth)
        .onAppear { typing = true }
    }

    private var question: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            TextField(
                givesPage ? "What should it do on this page?" : "Ask about this page", text: $words, axis: .vertical
            )
            .textFieldStyle(.plain).font(.ui(TextSize.body)).lineLimit(2...8)
            .focused($typing).onSubmit(send)
            if let site = about?.gives, target?.isHere(app) == true {
                Toggle(isOn: $uses) {
                    Text("Let the agent use this page").font(.ui(TextSize.row))
                    Text("It clicks and types as you, only on \(site)")
                        .font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                .toggleStyle(.checkbox)
            }
            HStack(spacing: Metrics.gapWide) {
                Menu {
                    if !choices.projects.isEmpty {
                        Section("New Chat") {
                            ForEach(choices.projects, id: \.self) { item in
                                Button(name(item)) { target = item }
                            }
                        }
                    }
                    if !choices.chats.isEmpty {
                        Section("Open Chats") {
                            ForEach(choices.chats, id: \.target) { item in
                                Button("\(name(item.target)) · \(item.project)") { target = item.target }
                            }
                        }
                    }
                } label: {
                    Text(verbatim: label).lineLimit(1)
                }
                .menuStyle(.button).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Send", action: send).keyboardShortcut(.defaultAction)
                    .disabled(target == nil || trimmed.isEmpty)
            }
        }
        .padding(.horizontal, Metrics.gapWide)
    }

    private struct Recent { let uri: String, icon: NSImage?, name: String, detail: String }
    /// The chats talked to last and the notes written in last.
    private var recent: [Recent] {
        choices.chats.prefix(3).compactMap { item in
            guard case .chat(let id, let title) = item.target else { return nil }
            return Recent(
                uri: TabURI.session(id), icon: app.catalog.icon(app.session(id)?.agent), name: title,
                detail: item.project)
        }
            + notes.map {
                Recent(uri: TabURI.file($0.path), icon: .symbol("note.text"), name: $0.name, detail: "")
            }
    }
    private func row(_ symbol: String, _ name: String, act: @escaping () -> Void) -> some View {
        AddRow(icon: .symbol(symbol), name: name, detail: "", act: act)
    }

    private var givesPage: Bool { uses && about?.gives != nil && target?.isHere(app) == true }
    private var trimmed: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func name(_ target: AskChoices.Target) -> String {
        switch target {
        case .chat(_, let title), .new(_, let title): title
        }
    }
    private var label: String {
        switch target {
        case .chat(_, let title): String(localized: "To: \(title)")
        case .new(_, let title): String(localized: "New chat in \(title)")
        case nil: String(localized: "No project yet")
        }
    }
    private func send() {
        guard let target, !trimmed.isEmpty else { return }
        onPick(.ask(trimmed, target, uses: givesPage))
    }
}

private struct AddRow: View {
    let icon: NSImage?, name: String, detail: String, act: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: act) {
            HStack(spacing: Metrics.gapWide) {
                Image(nsImage: icon ?? .symbol("bubble.left")).resizable().scaledToFit()
                    .frame(width: Metrics.iconSlot, height: Metrics.iconSlot)
                Text(verbatim: name).font(.ui(TextSize.row)).lineLimit(1)
                Spacer(minLength: Metrics.gapWide)
                Text(verbatim: detail).font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, Metrics.gapWide)
            .frame(height: Metrics.rowSection)
            .rowPlate(hovered: hovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}
