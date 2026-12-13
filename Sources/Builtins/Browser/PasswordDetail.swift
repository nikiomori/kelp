import Core
import DesignKit
import KelpKit
import LocalAuthentication
import SwiftUI

/// The chosen password: its site and username, the password as dots until the Mac's owner asks for it, its tags, and
/// what they let agents do.
struct PasswordDetail: View {
    let app: AppModel, store: UUID?, entry: BrowserPasswords.Entry, tags: [String]
    private var book: PasswordBook { app.part { PasswordBook() } }
    @State private var shown: String?
    private static let labelWidth: CGFloat = 78, tile: CGFloat = 34

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Metrics.inset) {
                    Image(nsImage: IconTile.site(entry.login.host, size: Self.tile)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Metrics.lineGap) {
                        Text(verbatim: entry.login.host).font(.ui(TextSize.body, weight: .semibold))
                        Text(verbatim: entry.login.username).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                    }
                }
                .padding(.bottom, Metrics.inset)
                line("Username") {
                    Text(verbatim: entry.login.username).textSelection(.enabled)
                } actions: {
                    Button("Copy") { copyText(entry.login.username) }
                        .accessibilityLabel(Text("Copy the username"))
                }
                line("Password") {
                    if let shown {
                        Text(verbatim: shown).font(.ui(TextSize.row).monospaced()).textSelection(.enabled)
                    } else {
                        // The same dots for every password, so they don't tell how long it is.
                        Text(verbatim: String(repeating: "•", count: 16)).accessibilityLabel(Text("Hidden"))
                    }
                } actions: {
                    Button(shown == nil ? "Show" : "Hide") { toggle() }
                        .accessibilityLabel(shown == nil ? Text("Show the password") : Text("Hide the password"))
                    Button("Copy") { copy() }.accessibilityLabel(Text("Copy the password"))
                }
                line("Tags") {
                    HStack(spacing: Metrics.gap) {
                        ForEach(entry.tags, id: \.self) { PasswordTag(name: $0) }
                        tagMenu
                    }
                }
                line("Agents") {
                    (Text(verbatim: entry.rule.said) + Text(verbatim: " ") + Text(from).foregroundStyle(.secondary))
                }
                line("Made by") { Text(Self.by(entry.made, style: .long)) }
                line("Last used") {
                    if let used = entry.used { Text(Self.by(used, time: .short)) } else { Text("not yet") }
                }
                Divider()
                Label {
                    Text(
                        Self.hasTouchID
                            ? String(localized: "Show and Copy ask for Touch ID")
                            : String(localized: "Show and Copy ask for your Mac’s password"))
                } icon: {
                    Image(systemName: Self.hasTouchID ? "touchid" : "lock")
                }
                .font(.ui(TextSize.caption)).foregroundStyle(.secondary).padding(.top, Metrics.gapWide)
            }
            .font(.ui(TextSize.row)).controlSize(.small).buttonStyle(BarButtonStyle())
            .padding(.horizontal, Metrics.pageInset).padding(.vertical, Metrics.pageTop)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear { shown = nil }
    }

    private func line(
        _ name: LocalizedStringKey, @ViewBuilder _ value: () -> some View,
        @ViewBuilder actions: () -> some View = { EmptyView() }
    ) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: Metrics.gapWide) {
                Text(name).foregroundStyle(.secondary)
                    .frame(width: TextSize.of(Self.labelWidth), alignment: .leading)
                value()
                Spacer(minLength: 0)
                actions()
            }
            .frame(minHeight: TextSize.of(Metrics.rowCard))
        }
    }

    private var tagMenu: some View {
        Menu {
            ForEach(tags, id: \.self) { tag in
                Toggle(
                    PasswordTag.title(tag),
                    isOn: Binding(get: { entry.tags.contains(tag) }, set: { wear(tag, $0) }))
            }
            Divider()
            Button("New Tag…") { newTag() }
            Button("What Each Tag Allows…") {
                app.extensions.run("workbench.openSettings", ["section": .string("browser")])
            }
        } label: {
            Image(systemName: "plus")
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().pointerMenu()
        .accessibilityLabel(Text("Change the tags"))
    }

    /// Where the rule comes from: "from the tag Work".
    private var from: String {
        entry.ruledBy.map { String(localized: "from the tag \(PasswordTag.title($0))") }
            ?? String(localized: "as all without a tag")
    }

    /// "you, 3 December" or "you, today 14:02".
    static func by(_ date: Date?, style: DateFormatter.Style = .medium, time: DateFormatter.Style = .none) -> String {
        guard let date else { return String(localized: "you") }
        let format = DateFormatter()
        (format.dateStyle, format.timeStyle, format.doesRelativeDateFormatting) = (style, time, true)
        format.formattingContext = .middleOfSentence   // "today", not "Today"
        return String(localized: "you, \(format.string(from: date))")
    }

    private static let hasTouchID: Bool = {
        let context = LAContext()
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }()

    private func toggle() {
        guard shown == nil else { return shown = nil }
        Task { shown = await book.reveal(entry.login, in: store) }
    }

    private func copy() {
        Task {
            if let password = await book.reveal(entry.login, in: store) { PasswordBook.copySecret(password) }
        }
    }

    private func wear(_ tag: String, _ on: Bool) {
        let login = entry.login, next = on ? entry.tags + [tag] : entry.tags.filter { $0 != tag }
        Task { await book.change(store) { try await $0.setTags(next, for: login) } }
    }

    private func newTag() {
        let login = entry.login, old = entry.tags
        Task {
            guard let name = await PasswordTags.ask(), !old.contains(name) else { return }
            let known = tags.contains(name)
            await book.change(store) {
                if !known { try await $0.set(.ask, for: name) }
                try await $0.setTags(old + [name], for: login)
            }
        }
    }
}
