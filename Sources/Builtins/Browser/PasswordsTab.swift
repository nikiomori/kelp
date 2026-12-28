import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// "passwords:": the passwords saved in the browser of the workspace's profile, found by name or tag, and the chosen
/// one beside them. An agent may know that the tab is open, not what is in it: the window's picture leaves it out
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

/// What the Passwords tab has read, and what of it the search and the tag leave.
struct PasswordList {
    var entries: [BrowserPasswords.Entry] = [], tags: [String] = []
    var needle = "", tag: String?

    var shown: [BrowserPasswords.Entry] {
        let words = needle.trimmingCharacters(in: .whitespaces)
        return entries.filter { entry in
            (tag.map(entry.tags.contains) ?? true)
                && (words.isEmpty || entry.login.host.localizedStandardContains(words)
                    || entry.login.username.localizedStandardContains(words))
        }
    }
    /// The password on show: the chosen one while it is listed, else the first.
    func current(_ chosen: BrowserPasswords.Login?) -> BrowserPasswords.Entry? {
        shown.first { $0.login == chosen } ?? shown.first
    }
    /// The one `step` rows from the chosen one, stopping at the ends.
    func next(to chosen: BrowserPasswords.Login?, by step: Int) -> BrowserPasswords.Login? {
        let rows = shown
        guard let at = rows.firstIndex(where: { $0.login == current(chosen)?.login }) else { return nil }
        return rows[min(max(at + step, 0), rows.count - 1)].login
    }
}

struct PasswordsPage: View {
    let app: AppModel, store: UUID?
    private var book: PasswordBook { app.part { PasswordBook() } }
    @State private var list: PasswordList?
    @State private var failed = false
    @State private var retries = 0
    @State private var chosen: BrowserPasswords.Login?
    @State private var hovered: BrowserPasswords.Login?
    @State private var editor: Editor?
    @State private var importing: PasswordImportSheet.Content?
    @State private var exporting = false
    private static let listWidth: CGFloat = 320

    enum Editor: Hashable, Identifiable {
        case add, replace(BrowserPasswords.Login)
        var id: Self { self }
        var login: BrowserPasswords.Login? { if case .replace(let login) = self { login } else { nil } }
    }

    var body: some View {
        LoadingPage(String(localized: "Reading the passwords…"), until: list != nil || failed) {
            if let list { filled(list) } else { error }
        }
        .task(id: [book.changes, retries]) { await read() }
        .sheet(item: $editor) { editor in
            PasswordEditor(replacing: editor.login, logins: list?.entries.map(\.login) ?? []) { login, password in
                try await BrowserPasswords(store: store).save(password, for: login)
                chosen = login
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
            PasswordExportSheet(count: list?.entries.count ?? 0) { Task { await book.export(store) } }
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
        if list.entries.isEmpty {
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
                if let entry = list.current(chosen) {
                    PasswordDetail(app: app, store: store, entry: entry, tags: list.tags).id(entry.login)
                        .contextMenu { menu(entry) }
                } else {
                    EmptyState(String(localized: "No Matches"), symbol: "magnifyingglass")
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
            ScrollView(.horizontal) {
                HStack(spacing: Metrics.gap) {
                    filter(nil, list) {
                        TagShape(
                            text: String(localized: "All \(list.entries.count)"), ink: .labelColor,
                            fill: list.tag == nil ? .fillSelected : .fillRest)
                    }
                    ForEach(list.tags, id: \.self) { tag in
                        filter(tag, list) { PasswordTag(name: tag, on: list.tag == tag) }
                    }
                }
                .padding(.horizontal, Metrics.gapWide)
            }
            .scrollIndicators(.never)
            .fixedSize(horizontal: false, vertical: true)
            rows(list)
        }
        .padding(.top, Metrics.gapWide)
    }

    private func filter(_ tag: String?, _ list: PasswordList, @ViewBuilder _ label: () -> some View) -> some View {
        Button {
            self.list?.tag = list.tag == tag ? nil : tag
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(list.tag == tag ? .isSelected : [])
    }

    private func rows(_ list: PasswordList) -> some View {
        let current = list.current(chosen)?.login
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: Metrics.lineGap) {
                    ForEach(list.shown) { row($0, on: $0.login == current) }
                }
                .padding(.horizontal, Metrics.rowPlateInset).padding(.bottom, Metrics.gapWide)
            }
            .focusable().focusEffectDisabled()
            .onMoveCommand { direction in
                guard direction == .up || direction == .down else { return }
                chosen = list.next(to: chosen, by: direction == .up ? -1 : 1)
                scroll.scrollTo(chosen)
            }
        }
    }

    private func row(_ entry: BrowserPasswords.Entry, on: Bool) -> some View {
        let lit = hovered == entry.login
        return Button {
            chosen = entry.login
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
                    Text(verbatim: manager).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                }
                ForEach(entry.tags, id: \.self) { PasswordTag(name: $0) }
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
        let login = entry.login, lent = entry.manager != nil
        Button("Copy Username") { copyText(login.username) }
        if lent {   // its password is the manager's: only what agents were allowed is Kelp's
            Divider()
            Button("Remove") { forget(login) }
        } else {
            Button("Replace Password…") { editor = .replace(login) }
            Divider()
            Button("Remove…") { remove(login) }
        }
    }

    private func forget(_ login: BrowserPasswords.Login) {
        Task { await book.change(store) { try await $0.remove(login) } }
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
            let lent = Bitwarden.of(app).account == nil ? [] : try await passwords.lent()
            let entries = try await (passwords.entries() + lent).sorted {
                ($0.login.origin, $0.login.username) < ($1.login.origin, $1.login.username)
            }
            let tags = try await passwords.rules().tags.map(\.name)
            guard !Task.isCancelled else { return }
            var next = list ?? PasswordList()
            (next.entries, next.tags) = (entries, tags)
            if let tag = next.tag, !tags.contains(tag) { next.tag = nil }
            (list, failed) = (next, false)
        } catch {
            if !Task.isCancelled { (list, failed) = (nil, true) }
        }
    }
}
