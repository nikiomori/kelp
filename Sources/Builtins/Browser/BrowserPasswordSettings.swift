import Core
import DesignKit
import KelpKit
import SwiftUI

/// Settings › Browser's way to the Passwords tab, and the tags with what each lets agents do. One WebKit store.
struct BrowserPasswordSettings: View {
    let app: AppModel
    let store: UUID?
    let profileName: String?

    var body: some View {
        TitledSection("Saved Passwords") {
            LabeledContent {
                Button("Open Passwords") {
                    app.workbench.open("passwords:")
                    app.workbench.bringToFront()
                }
            } label: {
                if let profileName { Text("Browser for \(profileName)") } else { Text("Shared browser") }
                Text("Stored in your Mac’s Keychain. Use ⋯ › Fill Saved Password in your own tab.")
                    .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            }
        }
        PasswordTags(app: app, store: store)
    }
}

/// The tags of saved passwords, each with how many wear it and what it lets agents do. With two tags on a password the
/// stricter one holds.
struct PasswordTags: View {
    let app: AppModel, store: UUID?
    private var book: PasswordBook { app.part { PasswordBook() } }
    @State private var rules: (tags: [BrowserPasswords.Tag], untagged: BrowserPasswords.Rule)?
    @State private var counts: [String: Int] = [:]
    @State private var failed = false
    @State private var retries = 0

    var body: some View {
        TitledSection("Password Tags") {
            Text("A tag says what agents may do with a password. With two tags, the stricter one holds.")
                .foregroundStyle(.secondary)
            if failed {
                LabeledContent {
                    Button("Try Again") { retries += 1 }
                } label: {
                    Text("Couldn’t load saved passwords from Keychain.").foregroundStyle(Color.textRed)
                }
            } else if let rules {
                ForEach(rules.tags, id: \.name) { tag in
                    row(tag.name, tag.rule, count: counts[tag.name] ?? 0)
                }
                picker(Text("No tag").foregroundStyle(.secondary), nil, rules.untagged)
                Button("Add Tag…") { add() }
            }
        }
        .task(id: [book.changes, retries]) { await read() }
    }

    @ViewBuilder private func row(_ name: String, _ rule: BrowserPasswords.Rule, count: Int) -> some View {
        let label = HStack(spacing: Metrics.gapWide) {
            PasswordTag(name: name)
            (count == 1 ? Text("1 password") : Text("\(count) passwords")).foregroundStyle(.secondary)
        }
        picker(label, name, rule).contextMenu {
            // One that a password wears stays: without it the password would fall to another rule.
            Button("Remove Tag") { Task { await book.change(store) { try await $0.removeTag(name) } } }
                .disabled(count > 0)
        }
    }

    private func picker(_ label: some View, _ tag: String?, _ rule: BrowserPasswords.Rule) -> some View {
        Picker(
            selection: Binding(
                get: { rule }, set: { next in Task { await book.change(store) { try await $0.set(next, for: tag) } } })
        ) {
            ForEach(BrowserPasswords.Rule.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
        } label: {
            label
        }
    }

    private func add() {
        let known = rules?.tags.map(\.name) ?? []
        Task {
            guard let name = await Self.ask(), !known.contains(name) else { return }
            await book.change(store) { try await $0.set(.ask, for: name) }
        }
    }

    /// Asks for a new tag's name; nil when none was given.
    static func ask() async -> String? {
        let name = await prompt(
            String(localized: "New Tag"), String(localized: "Agents ask you first, until you change it in Settings."),
            action: String(localized: "Add"))
        return name.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    private func read() async {
        let passwords = BrowserPasswords(store: store)
        do {
            let next = try await passwords.rules(), worn = try await passwords.entries().flatMap(\.tags)
            guard !Task.isCancelled else { return }
            (rules, counts, failed) = (next, Dictionary(worn.map { ($0, 1) }, uniquingKeysWith: +), false)
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
