import AppKit
import Core
import CorePasswords
import KelpKit
import LocalAuthentication
import os

/// What the places that show passwords share (the Passwords tab, Settings › Browser, a page's fill): a change made in
/// one is read again by the others. It holds no password.
@MainActor @Observable
final class PasswordBook {
    /// Counts the changes, so a view that reads the passwords reads them again after each.
    private(set) var changes = 0
    /// Asks the Mac's owner to show it's them. Tests answer for them.
    @ObservationIgnored var unlock: @MainActor (_ reason: String) async -> Bool = PasswordBook.owner

    /// Changes what is saved for `store`. Returns whether it went through; a failure is a banner.
    @discardableResult
    func change(_ store: UUID?, _ body: (BrowserPasswords) async throws -> Void) async -> Bool {
        do {
            try await body(BrowserPasswords(store: store))
            changes += 1
            return true
        } catch {
            Banner.show(String(localized: "Couldn’t change the passwords in your Keychain."), style: .error)
            return false
        }
    }

    /// The password of `login` to show or copy, once the Mac's owner said it's them; nil when they didn't.
    func reveal(_ login: BrowserPasswords.Login, in store: UUID?) async -> String? {
        await reveal(login) {
            try await BrowserPasswords(store: store).password(for: login)
        } orSay: {
            String(localized: "Couldn’t read the password from your Keychain.")
        }
    }

    /// The same for a password that is in the user's `manager`.
    func reveal(_ login: BrowserPasswords.Login, from manager: String, _ app: AppModel) async -> String? {
        await reveal(login) {
            try await LoginSources.password(for: login, in: manager, app)
        } orSay: {
            String(localized: "Couldn’t read the password from \(manager).")
        }
    }

    private func reveal(
        _ login: BrowserPasswords.Login, _ read: () async throws -> String?, orSay failure: () -> String
    ) async -> String? {
        guard await unlock(String(localized: "show the password for \(login.host)")) else { return nil }
        do { if let password = try await read() { return password } } catch {
            Logger.kelp("browser").error("reading a password: \(error)")
        }
        Banner.show(failure(), style: .error)
        return nil
    }

    /// Writes all passwords of `store` to the file `choose` gives, once the Mac's owner said it's them. Returns whether
    /// it did; a failure is a banner.
    @discardableResult
    func export(_ store: UUID?, to choose: () async -> URL? = PasswordExportSheet.choose) async -> Bool {
        guard await unlock(String(localized: "export your passwords")), let url = await choose() else { return false }
        do {
            try await PasswordExportSheet.write(BrowserPasswords(store: store).exported(), to: url)
            return true
        } catch {
            Banner.show(
                String(localized: "Couldn’t export the passwords: \(error.localizedDescription)"), style: .error)
            return false
        }
    }

    /// The browser store of `workspace`'s profile; nil for the one profiles share.
    static func store(of workspace: String?, _ app: AppModel) -> UUID? {
        let profile = app.profile(ofWorkspace: workspace)
        return profile.ownBrowser ? profile.browserStore : nil
    }

    /// Touch ID, or the Mac's password.
    private static func owner(_ reason: String) async -> Bool {
        await withCheckedContinuation { answer in
            LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { isOwner, _ in
                answer.resume(returning: isOwner)   // when not, the Mac's own dialog said why
            }
        }
    }

    /// Puts a password on the clipboard, marked as a secret for clipboard managers, and takes it off after a minute
    /// unless something else was copied since.
    /// Limit: until then any program of the user's can read it there, an agent's shell too.
    @discardableResult
    static func copySecret(_ text: String, to board: NSPasteboard = .general, for time: Duration = .seconds(60))
        -> Task<Void, any Error>
    {
        board.clearContents()
        board.setString(text, forType: .string)
        board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        let count = board.changeCount
        return Task {
            try await Task.sleep(for: time)
            if board.changeCount == count { board.clearContents() }
        }
    }
}

extension BrowserPasswords.Login {
    /// The site without the scheme, which is always https.
    var host: String { BrowserPasswords.site(origin) }
}
