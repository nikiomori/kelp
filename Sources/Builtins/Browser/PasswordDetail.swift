import Core
import DesignKit
import KelpKit
import LocalAuthentication
import SwiftUI

/// The chosen password: its site and username, the password as dots until the Mac's owner asks for it, and what
/// agents may do with it.
struct PasswordDetail: View {
    let app: AppModel, store: UUID?, entry: BrowserPasswords.Entry
    private var book: PasswordBook { app.part { PasswordBook() } }
    @State private var shown: String?
    private static let tile: CGFloat = 34

    var body: some View {
        DetailPage {
            HStack(spacing: Metrics.inset) {
                Image(nsImage: IconTile.site(entry.login.host, size: Self.tile)).accessibilityHidden(true)
                Text(verbatim: entry.login.host).font(.ui(TextSize.body, weight: .semibold))
            }
            .padding(.bottom, Metrics.inset)
            DetailLine("Account") {
                Text(verbatim: entry.login.username).textSelection(.enabled)
            } actions: {
                Button("Copy") { copyText(entry.login.username) }.accessibilityLabel(Text("Copy the username"))
            }
            DetailLine("Password") {
                password
            } actions: {
                if entry.manager == nil {
                    Button(shown == nil ? "Show" : "Hide") { toggle() }.help(Text(verbatim: Self.asksOwner))
                        .accessibilityLabel(shown == nil ? Text("Show the password") : Text("Hide the password"))
                    Button("Copy") { copy() }.help(Text(verbatim: Self.asksOwner))
                        .accessibilityLabel(Text("Copy the password"))
                }
            }
            if let purpose = entry.purpose {
                DetailLine("For") { Text(verbatim: purpose).textSelection(.enabled) }
            }
            AgentsLine(app: app, store: store, entries: [entry])
            if let maker = entry.maker {
                DetailLine("Made by") { Text(verbatim: who(maker, entry.made)) }
            }
            if let used = entry.used {
                DetailLine("Last used") { Text(verbatim: who(entry.user, used, time: .short)) }
            }
        }
        .onDisappear { shown = nil }
    }

    @ViewBuilder private var password: some View {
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
    }

    /// The chat that did it, or the user, and when: "Claude in “Search ranking”, 12 December".
    private func who(
        _ chat: BrowserPasswords.Chat?, _ date: Date?, time: DateFormatter.Style = .none
    ) -> String {
        guard let chat else { return Self.by(date, time: time) }
        let name = String(localized: "\(app.catalog.name(chat.agent)) in “\(chat.title)”")
        return [name, date.map { Self.day($0, .medium, time) }].compactMap { $0 }.joined(separator: ", ")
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

    /// Who may see the password.
    private static let asksOwner =
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        ? String(localized: "Show and Copy ask for Touch ID")
        : String(localized: "Show and Copy ask for your Mac’s password")

    private func toggle() {
        guard shown == nil else { return shown = nil }
        Task { shown = await book.reveal(entry.login, in: store) }
    }

    private func copy() {
        Task {
            if let password = await book.reveal(entry.login, in: store) { PasswordBook.copySecret(password) }
        }
    }
}

/// Several logins chosen in the list, to say at once what agents may do with them.
struct PasswordsChosen: View {
    let app: AppModel, store: UUID?, entries: [BrowserPasswords.Entry]

    var body: some View {
        DetailPage {
            Text("\(entries.count) logins").font(.ui(TextSize.body, weight: .semibold)).padding(.bottom, Metrics.inset)
            AgentsLine(app: app, store: store, entries: entries)
        }
    }
}

/// What agents may do with the logins, as the menu that changes it.
private struct AgentsLine: View {
    let app: AppModel, store: UUID?, entries: [BrowserPasswords.Entry]

    var body: some View {
        let rules = Set(entries.map(\.rule)), logins = Set(entries.map(\.login))
        DetailLine("Agents") {
            RuleMenu(rule: rules.count == 1 ? rules.first : nil, name: \.choice) { rule in
                Task { await app.part { PasswordBook() }.change(store) { try await $0.set(rule, for: logins) } }
            }
        }
    }
}

private struct DetailPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                content
                Divider()
            }
            .font(.ui(TextSize.row)).controlSize(.small).buttonStyle(BarButtonStyle())
            .padding(.horizontal, Metrics.pageInset).padding(.vertical, Metrics.pageTop)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A line of a login's page: its name, what it says, and what can be done with it.
private struct DetailLine<Value: View, Actions: View>: View {
    private let name: LocalizedStringKey, value: Value, actions: Actions
    private static var width: CGFloat { 88 }

    init(
        _ name: LocalizedStringKey, @ViewBuilder _ value: () -> Value,
        @ViewBuilder actions: () -> Actions = { EmptyView() }
    ) {
        (self.name, self.value, self.actions) = (name, value(), actions())
    }

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: Metrics.gapWide) {
                Text(name).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: TextSize.of(Self.width), alignment: .leading)
                value
                Spacer(minLength: 0)
                actions
            }
            .frame(minHeight: TextSize.of(Metrics.rowCard))
        }
    }
}
