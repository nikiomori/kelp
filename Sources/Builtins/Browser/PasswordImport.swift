import Core
import CorePasswords
import DesignKit
import Foundation
import KelpKit
import SwiftUI
import UniformTypeIdentifiers
import os

/// What another manager's exported file would bring, read before anything is saved.
struct PasswordImport {
    typealias Row = PasswordFile.Row
    let url: URL, file: PasswordFile
    /// Those that neither Kelp nor Bitwarden has.
    let new: [Row]
    /// How many Bitwarden and Kelp have already, and how many with another password, which stays.
    let had: [Had]
    struct Had: Equatable { let place: String, same: Int, other: Int }
    /// What agents may do with a login of Kelp's that the user hasn't decided on.
    let rule: BrowserPasswords.Rule
    /// The manager they can go to: Bitwarden, where it is open.
    let manager: String?
    /// What agents may do with the new ones: in Kelp (`stays`), or in the manager, where they ask at the least.
    func rule(stays: Bool) -> BrowserPasswords.Rule { stays || manager == nil ? rule : rule.atLeast(.ask) }

    /// What is in the file and nowhere in Kelp; nil for nothing.
    var staying: String? { left.isEmpty ? nil : left.joined(separator: ", ") }
    /// The same once the new ones came in, with the passwords that differ from those the user has.
    var onlyThere: String? {
        let other = had.reduce(0) { $0 + $1.other }
        let all = (other > 0 ? [String(localized: "\(other) with another password")] : []) + left
        return all.isEmpty ? nil : all.joined(separator: ", ")
    }
    private var left: [String] {
        [
            (file.withoutHTTPS, String(localized: "\(file.withoutHTTPS) without an https address")),
            (file.withoutName, String(localized: "\(file.withoutName) without a username")),
            (file.repeated, String(localized: "\(file.repeated) with a second password")),
            (file.others, String(localized: "\(file.others) without a password")), (file.codes, codes),
            (file.notes, notes), (file.hasFolders ? 1 : 0, String(localized: "folders and tags"))
        ].filter { $0.0 > 0 }.map(\.1)
    }
    private var codes: String { String(localized: "\(file.codes) one-time codes") }
    private var notes: String { String(localized: "\(file.notes) notes") }

    /// Reads the file and what is there already: in Kelp's `store`, and in Bitwarden while that is open.
    @MainActor static func read(_ url: URL, for store: UUID?, beside bitwarden: Bitwarden) async throws
        -> PasswordImport
    {
        let file = try await Task.detached { try PasswordFile(Data(contentsOf: url)) }.value
        let vault = BrowserPasswords(store: store), kelp = try await vault.unsaved(file.rows)
        var new = kelp.new, had: [Had] = [], manager: String?
        if bitwarden.isOpen {
            do {
                let there = try await bitwarden.compare(new)
                new.removeAll { there.same.contains($0.login) || there.other.contains($0.login) }
                had.append(Had(place: bitwarden.name, same: there.same.count, other: there.other.count))
                manager = bitwarden.name
            } catch { Logger.kelp("browser").error("comparing a file with Bitwarden: \(error)") }
        }
        had.append(
            Had(place: "Kelp", same: file.rows.count - kelp.new.count - kelp.differing, other: kelp.differing))
        return try await PasswordImport(
            url: url, file: file, new: new, had: had, rule: vault.undecided(), manager: manager)
    }

    /// Asks for the file, starting in `folder`; nil when cancelled.
    @MainActor static func choose(in folder: URL? = nil) async -> URL? {
        let panel = NSOpenPanel()
        if let folder { panel.directoryURL = folder }
        panel.allowedContentTypes = [.commaSeparatedText, .json]
        panel.prompt = String(localized: "Choose")
        panel.message = String(
            localized: "Choose the file that Bitwarden, 1Password, Chrome, Firefox or Apple Passwords exported.")
        return await runSheet(panel) == .OK ? panel.url : nil
    }
}

/// The sheet over the Passwords tab: what will come and where it goes, then, once it did, whether to delete the file.
/// Or why a file won't do.
struct PasswordImportSheet: View {
    enum Content { case found(PasswordImport), refused(PasswordFile.Unreadable) }
    let app: AppModel, store: UUID?, content: Content
    private var bitwarden: Bitwarden { .of(app) }
    @Environment(\.dismiss) private var dismiss
    /// Whether they stay in Kelp, where they could go to Bitwarden.
    @State private var stays = false
    @State private var busy = false
    @State private var imported: Int?
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.inset) {
            switch content {
            case .refused(let why): refused(why)
            case .found(let found): if let imported { done(imported, found) } else { review(found) }
            }
        }
        .interactiveDismissDisabled(busy)
        .padding(Metrics.sheetInset)
        .frame(width: Metrics.sheetWidth, alignment: .leading)
    }

    @ViewBuilder private func refused(_ why: PasswordFile.Unreadable) -> some View {
        Group {
            if why == .encrypted { Text("This file is encrypted") } else { Text("No passwords found in this file") }
        }.font(.ui(TextSize.body, weight: .semibold))
        Group {
            if why == .encrypted {
                Text("In Bitwarden, export again and choose .csv or .json without encryption.")
            } else {
                Text(
                    "Kelp reads the .csv files that Bitwarden, 1Password, Chrome, Firefox and Apple Passwords export, and Bitwarden’s .json."
                )
            }
        }.fixedSize(horizontal: false, vertical: true)
        HStack {
            Spacer()
            Button("OK") { dismiss() }.keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder private func review(_ found: PasswordImport) -> some View {
        Group {
            if found.new.isEmpty { Text("No new passwords") } else { Text("Import \(found.new.count) passwords?") }
        }.font(.ui(TextSize.body, weight: .semibold))
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Metrics.gapWide, verticalSpacing: Metrics.gapWide)
        {
            if !found.new.isEmpty {
                line(found.new.count) {
                    Text("new")
                    detail(Text(verbatim: found.rule(stays: stays).heading))
                }
            }
            ForEach(found.had, id: \.place) { had in
                if had.same > 0 {
                    line(had.same) {
                        Text("already in \(had.place)")
                        detail(Text("Skipped"))
                    }
                }
                if had.other > 0 {
                    line(had.other) {
                        Text("in \(had.place) with another password")
                        detail(Text("Yours stay as they are"))
                    }
                }
            }
            if let staying = found.staying {
                Divider()
                Text("Not coming over: \(staying). They stay in the file.")
                    .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let manager = found.manager, !found.new.isEmpty {
                Divider()
                Picker("Save to", selection: $stays) {
                    Label(manager, systemImage: LoginSources.symbol(manager)).tag(false)
                    Label {
                        Text(verbatim: "Kelp")
                    } icon: {
                        Image(systemName: "key")
                    }.tag(true)
                }
                .fixedSize()
            }
        }
        HStack(spacing: Metrics.gapWide) {
            Spacer()
            if found.new.isEmpty {
                Button("OK") { dismiss() }.keyboardShortcut(.defaultAction)
            } else {
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Import") { bringIn(found) }.keyboardShortcut(.defaultAction)
            }
        }
        .disabled(busy)
    }

    @ViewBuilder private func done(_ count: Int, _ found: PasswordImport) -> some View {
        Text("\(count) passwords imported").font(.ui(TextSize.body, weight: .semibold))
        if found.manager != nil, !stays { moving(found.new) }
        Text(
            "\(found.url.lastPathComponent) still holds all of them as plain text, where any program can read them. Delete it?"
        )
        .fixedSize(horizontal: false, vertical: true)
        Group {
            if let only = found.onlyThere {
                Text("Only in that file: \(only). It is deleted for good, not moved to the Trash.")
            } else {
                Text("It is deleted for good, not moved to the Trash.")
            }
        }
        .font(.ui(TextSize.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if let failure { Text(verbatim: failure).font(.ui(TextSize.caption)).foregroundStyle(Color.textRed) }
        HStack(spacing: Metrics.gapWide) {   // neither is the default: deleting can't be undone
            Spacer()
            Button("Keep File", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Delete File") { delete(found.url) }
        }
    }

    /// How many of `rows` Bitwarden has. The rest goes on without this sheet; closed, it says no more.
    @ViewBuilder private func moving(_ rows: [PasswordImport.Row]) -> some View {
        if let saved = bitwarden.saved.map(Set.init) {
            let there = rows.count { saved.contains($0.login) }
            VStack(alignment: .leading, spacing: Metrics.gapTight) {
                ProgressView(value: Double(there), total: Double(rows.count))
                Group {
                    if there == rows.count {
                        Text("All of them are in Bitwarden.")
                    } else {
                        Text("\(there) of \(rows.count) are in Bitwarden. Kelp keeps the others.")
                    }
                }
                .font(.ui(TextSize.caption)).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }

    @ViewBuilder private func line(_ count: Int, @ViewBuilder _ text: () -> some View) -> some View {
        Divider()
        GridRow {
            Text(count, format: .number).fontWeight(.semibold).monospacedDigit().gridColumnAlignment(.trailing)
            VStack(alignment: .leading, spacing: Metrics.lineGap) { text() }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func detail(_ text: Text) -> some View {
        text.font(.ui(TextSize.caption)).foregroundStyle(.secondary)
    }

    /// All are saved in Kelp at once. Those for Bitwarden move there one by one, also once this sheet is closed.
    private func bringIn(_ found: PasswordImport) {
        let manager = stays ? nil : found.manager
        busy = true
        Task {
            var count: Int?
            await app.part { PasswordBook() }.change(store) { count = try await $0.add(found.new, for: manager) }
            if manager != nil { bitwarden.moveIn() }
            (imported, busy) = (count, false)
            if count == nil { dismiss() }   // a banner said why
        }
    }

    private func delete(_ file: URL) {
        do {
            try FileManager.default.removeItem(at: file)
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}
