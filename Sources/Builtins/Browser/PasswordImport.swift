import Core
import DesignKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// What another manager's exported file would bring to one browser store, read before anything is saved.
struct PasswordImport {
    typealias Row = PasswordFile.Row
    let url: URL, file: PasswordFile, new: [Row]
    /// How many are in Kelp already with another password, which stays.
    let differing: Int

    /// The tags that come with the new passwords. Private isn't one of them: they all get it.
    var tags: [String] {
        var seen: Set = [BrowserPasswords.Tag.hidden]
        return new.flatMap(\.tags).filter { seen.insert($0).inserted }
    }
    /// What is in the file and nowhere in Kelp; nil for nothing.
    var staying: String? {
        let left = [
            (file.withoutHTTPS, String(localized: "\(file.withoutHTTPS) without an https address")),
            (file.withoutName, String(localized: "\(file.withoutName) without a username")),
            (file.repeated, String(localized: "\(file.repeated) with a second password")),
            (file.others, String(localized: "\(file.others) without a password")), (file.codes, codes),
            (file.notes, notes)
        ]
        let said = left.filter { $0.0 > 0 }.map(\.1)
        return said.isEmpty ? nil : said.joined(separator: ", ")
    }
    private var codes: String { String(localized: "\(file.codes) one-time codes") }
    private var notes: String { String(localized: "\(file.notes) notes") }

    static func read(_ url: URL, for store: UUID?) async throws -> PasswordImport {
        let file = try await Task.detached { try PasswordFile(Data(contentsOf: url)) }.value
        let found = try await BrowserPasswords(store: store).unsaved(file.rows)
        return PasswordImport(url: url, file: file, new: found.new, differing: found.differing)
    }

    /// Asks for the file; nil when cancelled.
    @MainActor static func choose() async -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .json]
        panel.prompt = String(localized: "Choose")
        panel.message = String(
            localized: "Choose the file that Bitwarden, 1Password, Chrome, Firefox or Apple Passwords exported.")
        return await runSheet(panel) == .OK ? panel.url : nil
    }
}

/// The sheet over the Passwords tab: what will come, then, once it did, whether to delete the file. Or why a file
/// won't do.
struct PasswordImportSheet: View {
    enum Content: Identifiable {
        case found(PasswordImport), refused(PasswordFile.Unreadable)
        var id: String { if case .found(let found) = self { found.url.path } else { "refused" } }
    }
    let content: Content
    /// Saves them; nil when that failed, which a banner said.
    let save: ([PasswordImport.Row]) async -> Int?
    @Environment(\.dismiss) private var dismiss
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
                    HStack(spacing: Metrics.gap) {
                        Text("new, each tagged")
                        PasswordTag(name: BrowserPasswords.Tag.hidden)
                    }
                    detail("Agents don’t know about them until you take the tag off.")
                }
            }
            if found.differing > 0 {
                line(found.differing) {
                    Text("already in Kelp with another password")
                    detail("Kelp keeps its own.")
                }
            }
            if !found.tags.isEmpty {
                line(found.tags.count) {
                    ViewThatFits(in: .horizontal) {
                        ForEach([4, 3, 2, 1], id: \.self) { tagged($0, in: found) }
                    }
                }
            }
            if let staying = found.staying {
                Divider()
                Text("Not coming over: \(staying). They stay in the file.")
                    .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        HStack(spacing: Metrics.gapWide) {
            Spacer()
            if found.new.isEmpty {
                Button("OK") { dismiss() }.keyboardShortcut(.defaultAction)
            } else {
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Import") { bringIn(found.new) }.keyboardShortcut(.defaultAction)
            }
        }
        .disabled(busy)
    }

    @ViewBuilder private func done(_ count: Int, _ found: PasswordImport) -> some View {
        Text("\(count) passwords imported").font(.ui(TextSize.body, weight: .semibold))
        Text(
            "\(found.url.lastPathComponent) still holds all of them as plain text, where any program can read them. Delete it?"
        )
        .fixedSize(horizontal: false, vertical: true)
        Group {
            if let staying = found.staying {
                Text("Only in that file: \(staying). It is deleted for good, not moved to the Trash.")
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

    @ViewBuilder private func line(_ count: Int, @ViewBuilder _ text: () -> some View) -> some View {
        Divider()
        GridRow {
            Text(count, format: .number).fontWeight(.semibold).monospacedDigit().gridColumnAlignment(.trailing)
            VStack(alignment: .leading, spacing: Metrics.lineGap) { text() }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func detail(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
    }

    private func tagged(_ count: Int, in found: PasswordImport) -> some View {
        HStack(spacing: Metrics.gap) {
            if found.file.hasFolders { Text("folders become tags:") } else { Text("tags come along:") }
            ForEach(found.tags.prefix(count), id: \.self) { PasswordTag(name: $0) }
            if found.tags.count > count {
                Text(verbatim: "+\(found.tags.count - count)").foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
    }

    private func bringIn(_ rows: [PasswordImport.Row]) {
        busy = true
        Task {
            imported = await save(rows)
            busy = false
            if imported == nil { dismiss() }
        }
    }

    private func delete(_ file: URL) {
        do {
            try FileManager.default.removeItem(at: file)
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}
