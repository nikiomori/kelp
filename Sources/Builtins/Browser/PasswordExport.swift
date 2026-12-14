import AppKit
import DesignKit
import SwiftUI
import UniformTypeIdentifiers

/// The question before all passwords go into a file: what it holds, who can read it, and who reads it next.
struct PasswordExportSheet: View {
    let count: Int
    let export: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.inset) {
            Text("Export \(count) passwords?").font(.ui(TextSize.body, weight: .semibold))
            Text(
                "The file holds every password as plain text. Any program on this Mac can read it, agents too. Delete it once you have used it."
            )
            .fixedSize(horizontal: false, vertical: true)
            Divider()
            Text(
                "Bitwarden, Chrome, Firefox and Kelp read this file. Tags go along as folders. Kelp asks for Touch ID next."
            )
            .font(.ui(TextSize.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Metrics.gapWide) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Export…") {
                    dismiss()
                    export()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Metrics.sheetInset)
        .frame(width: Metrics.sheetWidth, alignment: .leading)
    }

    /// Asks where the file goes; nil when cancelled.
    @MainActor static func choose() async -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = String(localized: "Kelp Passwords") + ".csv"
        return await runSheet(panel) == .OK ? panel.url : nil
    }

    /// Writes the file so that only this Mac's user can open it, from its first byte on and over an older file too.
    nonisolated static func write(_ text: String, to url: URL) async throws {
        let fd = open(url.path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path]) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard fchmod(fd, 0o600) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        try file.write(contentsOf: Data(text.utf8))
        try file.close()
    }
}
