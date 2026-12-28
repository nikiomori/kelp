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
                    if let manager = entry.manager {
                        Text("In \(manager)")
                    } else if let shown {
                        Text(verbatim: shown).font(.ui(TextSize.row).monospaced()).textSelection(.enabled)
                    } else if let manager = entry.waits {
                        // Open and still not there: its server can't be reached.
                        if Bitwarden.of(app).isOpen {
                            Text("In Kelp until \(manager) can be reached")
                        } else {
                            Text("In Kelp until \(manager) is open")
                        }
                    } else {
                        // The same dots for every password, so they don't tell how long it is.
                        Text(verbatim: String(repeating: "•", count: 16)).accessibilityLabel(Text("Hidden"))
                    }
                } actions: {
                    if entry.manager == nil {
                        Button(shown == nil ? "Show" : "Hide") { toggle() }
                            .accessibilityLabel(shown == nil ? Text("Show the password") : Text("Hide the password"))
                        Button("Copy") { copy() }.accessibilityLabel(Text("Copy the password"))
                    }
                }
                if let purpose = entry.purpose {
                    line("For") { Text(verbatim: purpose).textSelection(.enabled) }
                }
                line("Tags") {
                    HStack(spacing: Metrics.gap) {
                        ForEach(entry.tags, id: \.self) { PasswordTag(name: $0) }
                        tagMenu
                    }
                }
                line("Agents") {
                    (Text(verbatim: entry.ruling.said) + Text(verbatim: " ") + Text(from).foregroundStyle(.secondary))
                } actions: {
                    if entry.ruling != entry.rule {
                        Button("Ask Again") { askAgain() }
                            .accessibilityLabel(Text("Ask before agents use this password"))
                    }
                }
                if entry.manager == nil || entry.maker != nil {
                    line("Made by") { who(entry.maker, entry.made, style: .long) }
                }
                line("Last used") {
                    if let used = entry.used { who(entry.user, used, time: .short) } else { Text("not yet") }
                }
                Divider()
                if entry.manager == nil { owners }
            }
            .font(.ui(TextSize.row)).controlSize(.small).buttonStyle(BarButtonStyle())
            .padding(.horizontal, Metrics.pageInset).padding(.vertical, Metrics.pageTop)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear { shown = nil }
    }

    /// Who may see the password.
    private var owners: some View {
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
        MoreMenu("plus", tip: String(localized: "Change the tags")) { menu in
            for tag in tags {
                let on = entry.tags.contains(tag)
                menu.add(PasswordTag.title(tag)) { wear(tag, !on) }.state = on ? .on : .off
            }
            menu.addItem(.separator())
            menu.add(String(localized: "New Tag…")) { newTag() }
            menu.add(String(localized: "What Each Tag Allows…")) {
                app.extensions.run("workbench.openSettings", ["section": .string("browser")])
            }
        }
    }

    /// Where the rule comes from: "from the tag Work", or the day the user let agents use it.
    private var from: String {
        if let allowed = entry.allowed, entry.ruling != entry.rule {
            return entry.maker == nil
                ? String(localized: "since you allowed it, \(Self.day(allowed))")
                : String(localized: "as it was made for them")
        }
        return entry.ruledBy.map { String(localized: "from the tag \(PasswordTag.title($0))") }
            ?? String(localized: "as all without a tag")
    }

    /// The chat that did it with its agent's icon, or the user: "Search ranking, 12 December".
    private func who(
        _ chat: BrowserPasswords.Chat?, _ date: Date?, style: DateFormatter.Style = .medium,
        time: DateFormatter.Style = .none
    ) -> some View {
        HStack(spacing: Metrics.gap) {
            if let chat {
                if let icon = app.catalog.icon(chat.agent, size: Metrics.iconSmall) { Image(nsImage: icon) }
                Text(
                    verbatim: [chat.title, date.map { Self.day($0, style, time) }].compactMap { $0 }.joined(
                        separator: ", "))
            } else {
                Text(Self.by(date, style: style, time: time))
            }
        }
    }

    /// "you, 3 December" or "you, today 14:02".
    static func by(_ date: Date?, style: DateFormatter.Style = .medium, time: DateFormatter.Style = .none) -> String {
        guard let date else { return String(localized: "you") }
        return String(localized: "you, \(day(date, style, time))")
    }

    static func day(_ date: Date, _ style: DateFormatter.Style = .long, _ time: DateFormatter.Style = .none) -> String {
        let format = DateFormatter()
        (format.dateStyle, format.timeStyle, format.doesRelativeDateFormatting) = (style, time, true)
        format.formattingContext = .middleOfSentence   // "today", not "Today"
        return format.string(from: date)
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

    private func askAgain() {
        let login = entry.login
        Task { await book.change(store) { try await $0.allow(login, false) } }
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
