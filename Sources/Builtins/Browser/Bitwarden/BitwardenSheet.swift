import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// "Connect Bitwarden": the server, the account and its master password, then the code when the account wants one. Only
/// the sheet holds what is typed.
struct BitwardenSheet: View {
    let bitwarden: Bitwarden
    let done: (Bool) -> Void

    enum Server: String, CaseIterable {
        case com = "https://vault.bitwarden.com", eu = "https://vault.bitwarden.eu", own = ""
    }
    @State private var server = Server.com
    @State private var own = ""
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var wanted: BitwardenTool.Question?
    @State private var given: CheckedContinuation<String?, Never>?
    @State private var work: Task<Void, Never>?
    @State private var failure: String?

    /// Shows the sheet and waits. Returns whether Bitwarden is connected.
    static func run(_ app: AppModel) async -> Bool {
        let window = NSWindow()
        let host = NSHostingController(
            rootView: BitwardenSheet(bitwarden: .of(app)) { [weak window] connected in
                guard let window else { return }
                window.sheetParent?.endSheet(window, returnCode: connected ? .OK : .cancel)
            })
        window.contentViewController = host
        return await runSheet(window) == .OK
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.inset) {
            Text("Connect Bitwarden").font(.ui(TextSize.body, weight: .semibold))
            Form {
                Group { account }.disabled(work != nil)
                if wanted != nil {
                    TextField("Code", text: $code).textContentType(.oneTimeCode).onSubmit { submit() }
                        .formField(Text("Code"))
                }
            }
            .formStyle(.columns)
            if let wanted {
                Group {
                    if wanted == .device {
                        Text("Bitwarden sent a code to your email, as this is a new device.")
                    } else {
                        Text("The code of your two-step login.")
                    }
                }
                .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    Text("Kelp gives it to Bitwarden’s own command-line tool and doesn’t keep it.")
                    Text("The tool comes from Bitwarden, a 46 MB download.")
                    Text("If you use two-step login, the code is asked next.")
                }
                .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let failure {
                Text(verbatim: failure).font(.ui(TextSize.caption)).foregroundStyle(Color.textRed)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Metrics.gapWide) {
                if work != nil, given == nil { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel) { cancel() }.keyboardShortcut(.cancelAction)
                Button("Connect") { submit() }.keyboardShortcut(.defaultAction)
                    .disabled(given == nil ? work != nil : code.isEmpty)
            }
        }
        .padding(Metrics.sheetInset)
        .frame(width: Metrics.sheetWidth)
        .keptFromAgents()
    }

    @ViewBuilder private var account: some View {
        Picker("Server", selection: $server) {
            Text(verbatim: "bitwarden.com").tag(Server.com)
            Text(verbatim: "bitwarden.eu").tag(Server.eu)
            Text("Your Own…").tag(Server.own)
        }
        .formField(Text("Server"))
        if server == .own {
            TextField("Address", text: $own, prompt: Text(verbatim: "https://vault.example.com"))
                .formField(Text("Address"))
        }
        TextField("Email", text: $email).textContentType(.username).formField(Text("Email"))
        SecureField("Password", text: $password, prompt: Text("Master password")).onSubmit { submit() }
            .privacySensitive().formField(Text("Password"))
    }

    /// The server's address as typed, or nil when it isn't one: a master password goes nowhere without https.
    static func address(_ server: Server, _ own: String) -> String? {
        guard server == .own else { return server.rawValue }
        let own = own.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: own.contains("://") ? own : "https://" + own), url.scheme == "https",
            url.host?.isEmpty == false
        else { return nil }
        return url.absoluteString
    }

    private func submit() {
        if let given {
            self.given = nil
            return given.resume(returning: code)
        }
        guard work == nil else { return }
        guard let address = Self.address(server, own) else {
            return failure = String(localized: "Enter your server’s https address.")
        }
        guard !email.isEmpty, !password.isEmpty else {
            return failure = String(localized: "Enter your email and master password.")
        }
        failure = nil
        work = Task {
            do {
                try await bitwarden.connect(server: address, email: email, password: password) { question in
                    await ask(question)
                }
                password = ""
                done(true)
            } catch { failure = error is CancellationError ? nil : AppModel.message(error) }
            (work, wanted, code) = (nil, nil, "")
        }
    }

    private func ask(_ question: BitwardenTool.Question) async -> String? {
        wanted = question
        return await withCheckedContinuation { given = $0 }
    }

    private func cancel() {
        given?.resume(returning: nil)
        given = nil
        work?.cancel()
        done(false)
    }
}
