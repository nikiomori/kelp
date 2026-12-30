import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// "passwords:": the passwords saved in the browser of the workspace's profile, found by name, and the chosen one
/// beside them. An agent may know that the tab is open, not what is in it: the window's picture leaves it out
/// (`keptFromAgents`).
@MainActor
func passwordsTab(uri: String, workspace: String?, app: AppModel) -> KelpKit.TabContent {   // not SwiftUI's
    HostedTabContent(
        uri: uri, title: String(localized: "Passwords"), icon: "key", app: app,
        PasswordsTab(app: app, workspace: workspace, own: UUID(uuidString: TabURI.body(uri))))
}

struct PasswordsTab: View {
    let app: AppModel, workspace: String?
    /// The store of a browser's space that has logins of its own, named in the tab's address.
    let own: UUID?
    var body: some View {
        let store = own ?? PasswordBook.store(of: workspace, app)
        if let own, BrowserPlace.isShut(own.uuidString, app) {
            EmptyState(String(localized: "This Space Is Locked"), symbol: "lock") {
                Text("Open it in the browser to see its passwords.")
            }
        } else {
            PasswordsPage(app: app, store: store).id(store)   // another profile's browser starts afresh
                .keptFromAgents()
        }
    }
}

/// What the Passwords tab has read, what of it the search leaves, and which logins are on show.
struct PasswordList {
    typealias Login = BrowserPasswords.Login
    var entries: [BrowserPasswords.Entry] = []
    var needle = ""
    /// The logins clicked, and the one ⇧-click takes the others from.
    private(set) var chosen: Set<Login> = [], anchor: Login?

    /// By what agents may do: the few the user decided on, then the long rest.
    var groups: [(rule: BrowserPasswords.Rule, entries: [BrowserPasswords.Entry])] {
        let words = needle.trimmingCharacters(in: .whitespaces)
        let found = entries.filter { entry in
            words.isEmpty || entry.login.host.localizedStandardContains(words)
                || entry.login.username.localizedStandardContains(words)
        }
        return [.use, .hidden, .ask].map { rule in (rule, found.filter { $0.rule == rule }) }
            .filter { !$0.entries.isEmpty }
    }
    var shown: [BrowserPasswords.Entry] { groups.flatMap(\.entries) }
    /// The groups as one list, headings among the logins: a login that goes to another group stays the same row, where
    /// SwiftUI would go on drawing one of a list in a list as it was when it moved.
    var rows: [Row] {
        groups.flatMap { group in [.heading(group.rule, group.entries.count)] + group.entries.map(Row.login) }
    }
    enum Row: Identifiable {
        case heading(BrowserPasswords.Rule, Int), login(BrowserPasswords.Entry)
        var id: AnyHashable {
            switch self {
            case .heading(let rule, _): rule
            case .login(let entry): entry.login
            }
        }
    }
    /// The logins on show: the chosen ones while they are listed, else the first.
    var current: [BrowserPasswords.Entry] {
        let rows = shown, on = rows.filter { chosen.contains($0.login) }
        return on.isEmpty ? Array(rows.prefix(1)) : on
    }

    /// A click on `login`: ⌘ adds it or takes it away, ⇧ takes all up to it.
    mutating func pick(_ login: Login, _ keys: NSEvent.ModifierFlags = []) {
        let rows = shown.map(\.login), now = current.map(\.login)
        if keys.contains(.shift), let from = rows.firstIndex(where: { $0 == anchor ?? now.first }),
            let to = rows.firstIndex(of: login)
        {
            chosen = Set(rows[min(from, to)...max(from, to)])
        } else {
            chosen = keys.contains(.command) ? Set(now).symmetricDifference([login]) : [login]
            anchor = login
        }
    }
    /// Goes `step` rows on from the one on show, stopping at the ends.
    mutating func move(by step: Int) {
        let rows = shown.map(\.login), now = current.map(\.login)
        guard let at = rows.firstIndex(where: { $0 == (now.contains { $0 == anchor } ? anchor : now.first) })
        else { return }
        pick(rows[min(max(at + step, 0), rows.count - 1)])
    }
}

/// What stands for a password manager beside its logins; a key for Kelp's own (`name` is nil).
struct ManagerMark: View {
    let name: String?
    var dimmed = false
    var body: some View {
        Image(systemName: name.map(LoginSources.symbol) ?? "key").font(.ui(TextSize.row))
            .foregroundStyle(dimmed ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color(nsColor: .textBlue)))
            .frame(width: TextSize.of(Metrics.iconSlot))
    }
}

struct PasswordsPage: View {
    let app: AppModel, store: UUID?
    private var book: PasswordBook { app.part { PasswordBook() } }
    @State private var list: PasswordList?
    @State private var failed = false
    @State private var retries = 0
    @State private var hovered: BrowserPasswords.Login?
    @State private var editor: Editor?
    @State private var importing: PasswordImportSheet.Content?
    @State private var exporting = false
    @State private var unlocking = false
    /// Whether the managers said what they have, or took too long to wait for: what they have comes when it comes.
    @State private var settled = false
    private var bitwarden: Bitwarden { .of(app) }
    private static let listWidth: CGFloat = 320

    /// What the list is read again for.
    private struct Reading: Equatable { let changes: Int, retries: Int, theirs: [BrowserPasswords.Theirs] }

    enum Editor: Hashable, Identifiable {
        case add, replace(BrowserPasswords.Login)
        var id: Self { self }
        var login: BrowserPasswords.Login? { if case .replace(let login) = self { login } else { nil } }
    }

    var body: some View {
        LoadingPage(String(localized: "Reading the passwords…"), until: list != nil && settled || failed) {
            if let list { filled(list) } else { error }
        }
        .task(id: LoginSources.connected(app).filter(\.isOpen).map(\.name)) {
            let wait = Task {
                try await Task.sleep(for: .seconds(1))
                settled = true
            }
            await LoginSources.list(app)
            wait.cancel()
            settled = true
        }
        .task(id: Reading(changes: book.changes, retries: retries, theirs: LoginSources.theirs(app))) { await read() }
        .sheet(isPresented: $unlocking) { UnlockCard(manager: bitwarden) { _ in unlocking = false } }
        .sheet(item: $editor) { editor in
            PasswordEditor(replacing: editor.login, logins: list?.entries.map(\.login) ?? []) { login, password in
                try await BrowserPasswords(store: store).save(password, for: login)
                if editor == .add { await Bitwarden.keeper(at: login.origin, app)?.take(login, from: store) }
                list?.pick(login)
                await book.change(store) { _ in }   // the others read again
            }
        }
        .sheet(item: $importing) { content in
            PasswordImportSheet(content: content) { rows in
                var count: Int?
                await book.change(store) { count = try await $0.add(rows) }
                return count
            }
        }
        .sheet(isPresented: $exporting) {
            PasswordExportSheet(count: list?.entries.count { $0.manager == nil } ?? 0) {
                Task { await book.export(store) }
            }
        }
    }

    private func additions(_ menu: NSMenu) {
        menu.add(String(localized: "Add Password…")) { editor = .add }
        menu.add(String(localized: "Import Passwords…")) { Task { await bringIn() } }
        menu.addItem(.separator())
        menu.add(String(localized: "Export Passwords…")) { exporting = true }
    }

    private func bringIn() async {
        guard let url = await PasswordImport.choose() else { return }
        do {
            importing = .found(try await PasswordImport.read(url, for: store))
        } catch let error as PasswordFile.Unreadable {
            importing = .refused(error)
        } catch { Banner.show(error.localizedDescription, style: .error) }
    }

    private var error: some View {
        EmptyState(String(localized: "Couldn’t Read the Passwords"), symbol: "key") {
            Text("Your Mac’s Keychain didn’t let Kelp in.")
        } actions: {
            Button("Try Again") { retries += 1 }
        }
    }

    @ViewBuilder private func filled(_ list: PasswordList) -> some View {
        if list.entries.isEmpty, !bitwarden.isConnected {
            EmptyState(String(localized: "No Passwords"), symbol: "key") {
                Text("Sign in to a site in the browser, or add a password here.")
            } actions: {
                Button("Import Passwords…") { Task { await bringIn() } }
                Button("Add Password…") { editor = .add }
            }
        } else {
            HStack(spacing: 0) {
                side(list).frame(width: TextSize.of(Self.listWidth))
                Divider()
                let current = list.current
                if let entry = current.first, current.count == 1 {
                    PasswordDetail(app: app, store: store, entry: entry) { unlocking = true }.id(entry.login)
                        .contextMenu { menu(entry) }
                } else if list.entries.isEmpty {
                    EmptyState(String(localized: "No Passwords"), symbol: "key")
                } else if current.isEmpty {
                    EmptyState(String(localized: "No Matches"), symbol: "magnifyingglass")
                } else {
                    PasswordsChosen(app: app, store: store, entries: current)
                }
            }
        }
    }

    private func side(_ list: PasswordList) -> some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            HStack(spacing: Metrics.gap) {
                SearchField(
                    String(localized: "Search"),
                    text: Binding(get: { self.list?.needle ?? "" }, set: { self.list?.needle = $0 }))
                MoreMenu("plus", tip: String(localized: "Add Passwords"), fill: additions)
            }
            .padding(.horizontal, Metrics.gapWide)
            rows(list)
            if bitwarden.isConnected { foot.padding(.top, -Metrics.gapWide) }
        }
        .padding(.top, Metrics.gapWide)
    }

    /// Whether Bitwarden is open, and where a new password goes.
    private var foot: some View {
        VStack(spacing: 0) {
            Divider()
            VStack(alignment: .leading, spacing: Metrics.gap) {
                HStack(spacing: Metrics.gap) {
                    ManagerMark(name: bitwarden.name, dimmed: !bitwarden.isOpen)
                    if bitwarden.isOpen { Text("Bitwarden is open") } else { Text("Bitwarden is locked") }
                    Spacer(minLength: Metrics.gap)
                    if bitwarden.isOpen {
                        Button(String(localized: "Lock (manager)", defaultValue: "Lock")) { bitwarden.lock() }
                    } else {
                        Button("Unlock…") { unlocking = true }
                    }
                }
                if bitwarden.isOpen {
                    HStack(spacing: Metrics.gap) {
                        ManagerMark(name: nil, dimmed: true)
                        Text("New passwords go to Bitwarden")
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .font(.ui(TextSize.row)).controlSize(.small).buttonStyle(BarButtonStyle())
            .padding(.horizontal, Metrics.gapWide).padding(.vertical, Metrics.gapWide)
        }
    }

    private func rows(_ list: PasswordList) -> some View {
        let current = Set(list.current.map(\.login))
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: Metrics.lineGap) {
                    ForEach(list.rows) { one in
                        switch one {
                        case .heading(let rule, let count): heading(rule.heading, count)
                        case .login(let entry): row(entry, on: current.contains(entry.login))
                        }
                    }
                }
                .padding(.horizontal, Metrics.rowPlateInset).padding(.bottom, Metrics.gapWide)
            }
            .focusable().focusEffectDisabled()
            .onMoveCommand { direction in
                guard direction == .up || direction == .down else { return }
                self.list?.move(by: direction == .up ? -1 : 1)
                self.list?.anchor.map { scroll.scrollTo(AnyHashable($0)) }
            }
        }
    }

    private func heading(_ title: String, _ count: Int) -> some View {
        HStack {
            Text(verbatim: title)
            Spacer()
            Text(count, format: .number).monospacedDigit()
        }
        .sectionHeading().padding(.horizontal, Metrics.gapWide).padding(.bottom, Metrics.gapTight)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }

    private func row(_ entry: BrowserPasswords.Entry, on: Bool) -> some View {
        let lit = hovered == entry.login
        return Button {
            list?.pick(entry.login, NSEvent.modifierFlags)
        } label: {
            HStack(spacing: Metrics.gapWide) {
                Image(nsImage: IconTile.site(entry.login.host, size: Metrics.control)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    Text(verbatim: entry.login.host).font(.ui(TextSize.row)).lineLimit(1)
                    Text(verbatim: entry.login.username).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: Metrics.gap)
                if let manager = entry.manager {
                    ManagerMark(name: manager).accessibilityLabel(Text("In \(manager)")).help(Text("In \(manager)"))
                }
            }
            .padding(.horizontal, Metrics.gapWide)
            .frame(minHeight: TextSize.of(Metrics.rowTwoLine))
            .background(
                Color(nsColor: on ? .fillSelected : lit ? .fillHover : .clear),
                in: RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous)
            )
            .contentShape(Rectangle())
            .animation(.hover(lit), value: lit)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .onHover { hovered = $0 ? entry.login : (hovered == entry.login ? nil : hovered) }
        .contextMenu { menu(entry) }
    }

    @ViewBuilder private func menu(_ entry: BrowserPasswords.Entry) -> some View {
        let login = entry.login
        Button("Copy Username") { copyText(login.username) }
        if entry.manager == nil {   // the others are changed in their manager
            Button("Replace Password…") { editor = .replace(login) }
            Divider()
            Button("Remove…") { remove(login) }
        }
    }

    private func remove(_ login: BrowserPasswords.Login) {
        let book = self.book, store = self.store
        Task {
            if await confirm(
                String(localized: "Remove saved password?"),
                detail: String(localized: "Remove the password for \(login.username) at \(login.host) from Keychain?"),
                action: String(localized: "Remove"), destructive: true)
            {
                await book.change(store) { try await $0.remove(login) }
            }
        }
    }

    private func read() async {
        let passwords = BrowserPasswords(store: store)
        do {
            let entries = try await passwords.entries(with: LoginSources.theirs(app))
            guard !Task.isCancelled else { return }
            var next = list ?? PasswordList()
            next.entries = entries
            (list, failed) = (next, false)
        } catch {
            if !Task.isCancelled { (list, failed) = (nil, true) }
        }
    }
}
