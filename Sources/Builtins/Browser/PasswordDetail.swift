import Core
import CorePasswords
import DesignKit
import KelpKit
import LocalAuthentication
import SwiftUI

/// The chosen password: its site and username, the password as dots until the Mac's owner asks for it, and what
/// agents may do with it.
struct PasswordDetail: View {
    let app: AppModel, store: UUID?, entry: BrowserPasswords.Entry
    /// Asks for the master password of the manager that has it.
    let unlock: () -> Void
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
                if isLocked {
                    Button("Unlock…", action: unlock)
                } else {
                    Button(shown == nil ? "Show" : "Hide") { toggle() }.help(Text(verbatim: Self.asksOwner))
                        .accessibilityLabel(shown == nil ? Text("Show the password") : Text("Hide the password"))
                    Button("Copy") { copy() }.help(Text(verbatim: Self.asksOwner))
                        .accessibilityLabel(Text("Copy the password"))
                }
            }
            AgentsLine(app: app, store: store, entries: [entry])
            if entry.manager != nil || !LoginSources.connected(app).isEmpty { keptIn }
            if let purpose = entry.purpose {
                DetailLine("For") { Text(verbatim: purpose).textSelection(.enabled) }
            }
            if let maker = entry.maker {
                DetailLine("Made by") { Text(verbatim: who(maker, entry.made)) }
            }
            if let used = entry.used {
                DetailLine("Last used") { Text(verbatim: who(entry.user, used, time: .short)) }
            }
        }
        .onDisappear { shown = nil }
        .onChange(of: isLocked) { shown = nil }
    }

    private var manager: (any LoginSource)? { LoginSources.connected(app).first { $0.name == entry.manager } }
    /// Whether its manager is closed, and opens with a password typed in Kelp. One that asks the user itself does so as
    /// they show the password.
    private var isLocked: Bool { manager.map { !$0.isOpen && !$0.asksItself } ?? false }

    private var keptIn: some View {
        DetailLine("Kept in") {
            HStack(spacing: Metrics.gap) {
                if let name = entry.manager { ManagerMark(name: name) }
                Text(verbatim: entry.manager ?? "Kelp")
            }
        } actions: {
            if let name = entry.manager, let home = manager?.home {
                Button("Open") { NSWorkspace.shared.openApplication(at: home, configuration: .init()) }
                    .accessibilityLabel(Text("Open \(name)"))
            }
        }
    }

    @ViewBuilder private var password: some View {
        if let name = entry.manager, isLocked {
            Text("In \(name), which is locked").foregroundStyle(.secondary)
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
        return [name, date.map { Self.day($0, time) }].compactMap { $0 }.joined(separator: ", ")
    }

    /// "you, 3 December" or "you, today 14:02".
    private static func by(_ date: Date?, time: DateFormatter.Style) -> String {
        guard let date else { return String(localized: "you") }
        return String(localized: "you, \(day(date, time))")
    }

    private static func day(_ date: Date, _ time: DateFormatter.Style) -> String {
        let format = DateFormatter()
        (format.dateStyle, format.timeStyle, format.doesRelativeDateFormatting) = (.medium, time, true)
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
        Task { shown = await reveal() }
    }

    private func reveal() async -> String? {
        guard let manager = entry.manager else { return await book.reveal(entry.login, in: store) }
        return await book.reveal(entry.login, from: manager, app)
    }

    private func copy() {
        Task {
            if let password = await reveal() { PasswordBook.copySecret(password) }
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
                let managers = Dictionary(entries.compactMap { one in one.manager.map { (one.login, $0) } }) { $1 }
                Task {
                    await app.part { PasswordBook() }.change(store) {
                        try await $0.set(rule, for: logins, in: managers)
                    }
                }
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
    private static var width: CGFloat { 92 }   // the longest name, "Учётная запись", on one line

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
                Text(name).foregroundStyle(.secondary).lineLimit(1)
                    .frame(width: TextSize.of(Self.width), alignment: .leading)
                value
                Spacer(minLength: 0)
                actions
            }
            .frame(minHeight: TextSize.of(Metrics.rowCard))
        }
    }
}
