import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// "Connect 1Password": what to turn on there first, as it is off until then, and which account when there are several.
struct OnePasswordSheet: View {
    let onePassword: OnePassword
    let done: (Bool) -> Void
    @State private var accounts: [OnePassword.Account] = []
    @State private var account: OnePassword.Account?
    @State private var work: Task<Void, Never>?
    @State private var failure: String?

    /// Shows the sheet and waits. Returns whether 1Password is connected.
    static func run(_ app: AppModel) async -> Bool {
        let window = NSWindow()
        let host = NSHostingController(
            rootView: OnePasswordSheet(onePassword: .of(app)) { [weak window] connected in
                guard let window else { return }
                window.sheetParent?.endSheet(window, returnCode: connected ? .OK : .cancel)
            })
        window.contentViewController = host
        return await runSheet(window) == .OK
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.inset) {
            Text("Connect 1Password").font(.ui(TextSize.body, weight: .semibold))
            VStack(alignment: .leading, spacing: Metrics.gap) {
                Text("In 1Password, open Settings › Developer and turn on “Integrate with 1Password CLI”.")
                Button("Open 1Password") { open() }
            }
            .fixedSize(horizontal: false, vertical: true)
            if accounts.count > 1 {
                Form {
                    Picker("Account", selection: $account) {
                        ForEach(accounts, id: \.self) { Text(verbatim: $0.name).tag(Optional($0)) }
                    }
                    .formField(Text("Account"))
                }
                .formStyle(.columns).disabled(work != nil)
            }
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                Text("1Password then asks you whether Kelp may read it, and again after 10 minutes without use.")
                Text("Kelp asks through 1Password’s own command-line tool, a 15 MB download.")
            }
            .font(.ui(TextSize.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let failure {
                Text(verbatim: failure).font(.ui(TextSize.caption)).foregroundStyle(Color.textRed)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Metrics.gapWide) {
                if work != nil { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel) {
                    work?.cancel()
                    done(false)
                }
                .keyboardShortcut(.cancelAction)
                Button("Connect") { connect() }.keyboardShortcut(.defaultAction).disabled(work != nil)
            }
        }
        .padding(Metrics.sheetInset)
        .frame(width: Metrics.sheetWidth)
        .keptFromAgents()
    }

    private func open() {
        guard let app = OnePassword.installed else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }

    private func connect() {
        failure = nil
        work = Task {
            defer { work = nil }
            do {
                if account == nil {
                    accounts = try await onePassword.accounts()
                    account = accounts.first
                    guard accounts.count < 2 else { return }   // the user picks one first
                }
                guard let account else { throw OnePasswordTool.Failure.unreachable }
                try await onePassword.connect(account)
                done(true)
            } catch { failure = error is CancellationError ? nil : AppModel.message(error) }
        }
    }
}
