import AppKit
import Core
import DesignKit
import KelpKit
import WebKit

extension BrowserTab {
    struct PasswordFillTarget: Equatable {
        let origin: String
        let store: UUID?
    }

    /// Only separately opened personal pages. A popup's opener could be a shared tab and retain access to its DOM.
    var passwordFillTarget: PasswordFillTarget? {
        guard isPersonal, !web.isLoading, let origin = BrowserPasswords.origin(web.url) else { return nil }
        return PasswordFillTarget(origin: origin, store: web.configuration.websiteDataStore.identifier)
    }

    /// Whether only the user was ever in this page, so their passwords may go in and be saved from it.
    var isPersonal: Bool {
        !agent && drive == nil && !giving.hadAgent && loginSite == nil && !openedByPage
            && web.configuration.websiteDataStore.isPersistent
    }

    /// Only the native menu calls this. Opening the menu itself never touches the Keychain.
    func chooseSavedPassword(at target: PasswordFillTarget, below sender: NSView) async {
        guard passwordFillTarget == target else { return }
        let passwords = BrowserPasswords(store: target.store)
        do {
            let logins = try await passwords.logins(for: target.origin)
            guard passwordFillTarget == target, sender.window != nil else { return }
            guard let first = logins.first else {
                Banner.show(String(localized: "No saved passwords for this site"))
                return
            }
            let login: BrowserPasswords.Login
            if logins.count == 1 {
                login = first
            } else {
                let choices = NSMenu()
                var picked: BrowserPasswords.Login?
                for entry in logins { choices.add(entry.username) { picked = entry } }
                sender.popUpMenuBelow(choices)
                guard let picked else { return }
                login = picked
            }
            await fill(login, at: target)
        } catch {
            if passwordFillTarget == target { Banner.show(String(localized: "Couldn’t fill the saved password")) }
        }
    }

    /// Puts `login` in the page's sign-in form, which the user chose in Kelp's own menu or list.
    func fill(_ login: BrowserPasswords.Login, at target: PasswordFillTarget) async {
        guard passwordFillTarget == target, login.origin == target.origin else { return }
        do {
            let password = try await BrowserPasswords(store: target.store).password(for: login)
            guard view.window != nil else { return }
            let filled = try await fillPassword(password, for: login, at: target)
            if filled {
                await app.part { PasswordBook() }.change(target.store) { try await $0.used(login) }
            } else if passwordFillTarget == target {
                Banner.show(String(localized: "No usable sign-in form on this page"))
            }
        } catch {
            if passwordFillTarget == target { Banner.show(String(localized: "Couldn’t fill the saved password")) }
        }
    }

    func fillPassword(_ password: String, for login: BrowserPasswords.Login, at target: PasswordFillTarget) async throws
        -> Bool
    {
        guard passwordFillTarget == target, login.origin == target.origin else { return false }
        // Reserve the web view before yielding to WebKit: an agent request must not race the fill, even after restore.
        usedSavedPassword = true
        return try await web.callAsyncJavaScript(
            Self.passwordFillScript,
            arguments: ["origin": target.origin, "username": login.username, "password": password],
            in: nil, contentWorld: Self.world) as? Bool == true
    }

    /// Puts a made password in the "new password" fields of the form the user clicked in. Returns the username typed
    /// there ("" when there is none yet), or nil when the form took nothing.
    func fillStrong(_ password: String, at target: PasswordFillTarget) async throws -> String? {
        guard passwordFillTarget == target else { return nil }
        usedSavedPassword = true   // before yielding, as above
        return try await web.callAsyncJavaScript(
            """
            \(LoginFormsJS.forms)
            const at = window.__kelpLogins?.at, form = at && location.origin === origin && freshForm(at);
            if (!form) return null;
            put(form.fresh, password);
            return form.user?.value || '';
            """, arguments: ["origin": target.origin, "password": password], in: nil, contentWorld: Self.world)
            as? String
    }

    /// Only inspect the main document and return a boolean. The page has no access to the script's arguments or
    /// JS prototypes. Its own input listeners are notified only after both values have been set. The form the user
    /// clicked in is the one meant; without a click there may be only one.
    private static let passwordFillScript = """
        if (window !== window.top || location.protocol !== 'https:' ||
            location.origin !== origin || self.origin !== origin) return false;
        \(LoginFormsJS.forms)
        const at = window.__kelpLogins?.at, around = at?.isConnected && formOf(at), clicked = around && signIn(around);
        const forms = clicked ? [clicked] : allForms().map(signIn).filter(f => f);
        if (forms.length !== 1) return false; // two sign-in forms: don't guess which one the person meant
        const {user, pw} = forms[0];
        if (user) user.value = username;
        if (pw) pw.value = password;
        tell([user, pw].filter(f => f));
        return true;
        """
}
