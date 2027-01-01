import AppKit
import Core
import CorePasswords
import DesignKit
import KelpKit
import WebKit

extension BrowserTab {
    struct PasswordFillTarget: Equatable {
        /// The site whose passwords fit there, and the one in the address bar: another when `frame` is another site's.
        let origin: String, page: String
        let store: UUID?
        /// The frame the fields are in; nil when they are the page's own.
        let frame: WKFrameInfo?

        init(origin: String, store: UUID?, frame: WKFrameInfo? = nil, page: String? = nil) {
            (self.origin, self.store, self.frame, self.page) = (origin, store, frame, page ?? origin)
        }
        /// The page's site, when the fields are in a frame of another's.
        var around: String? { page == origin ? nil : page }
    }

    /// Whether the page `target` was made for is still the one here.
    func holds(_ target: PasswordFillTarget) -> Bool {
        passwordFillTarget == PasswordFillTarget(origin: target.page, store: target.store)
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
                let picked: BrowserPasswords.Login? = await withCheckedContinuation { done in
                    let choices = NSMenu()
                    var picked: BrowserPasswords.Login?
                    for entry in logins { choices.add(entry.username) { picked = entry } }
                    sender.popUpMenuBelow(choices) { done.resume(returning: picked) }
                }
                // The page may have gone elsewhere while the menu was open.
                guard let picked, passwordFillTarget == target else { return }
                login = picked
            }
            await fill(login, at: target)
        } catch {
            if passwordFillTarget == target { Banner.show(String(localized: "Couldn’t fill the saved password")) }
        }
    }

    /// Puts `login` in the page's sign-in form, which the user chose in Kelp's own menu or list. Its password is in
    /// their password `manager`, when there is one.
    func fill(
        _ login: BrowserPasswords.Login, from manager: String? = nil, at target: PasswordFillTarget
    ) async {
        guard holds(target), login.origin == target.origin else { return }
        do {
            let passwords = BrowserPasswords(store: target.store)
            let password =
                if let manager { try await LoginSources.password(for: login, in: manager, app) } else {
                    try await passwords.password(for: login)
                }
            guard let password else { return Banner.show(String(localized: "Couldn’t fill the saved password")) }
            guard view.window != nil else { return }
            let filled = try await fillPassword(password, for: login, at: target)
            if filled, manager != nil {
                logins.filled = (login.origin, password)
            } else if filled {
                await app.part { PasswordBook() }.change(target.store) { try await $0.used(login) }
            } else if holds(target) {
                Banner.show(String(localized: "No usable sign-in form on this page"))
            }
        } catch {
            if holds(target) { Banner.show(String(localized: "Couldn’t fill the saved password")) }
        }
    }

    /// Closes the page to agents before WebKit is asked for anything: an agent request must not race the fill, even
    /// after restore. The page around a frame is marked as the frame is (`signInShownJS`).
    private func reserve(_ target: PasswordFillTarget) async throws {
        usedSavedPassword = true
        filledFrame = target.frame
        guard target.frame != nil else { return }
        _ = try await web.callAsyncJavaScript(
            "window.__kelpFilled ||= []; return 0", arguments: [:], in: nil, contentWorld: Self.world)
    }

    func fillPassword(_ password: String, for login: BrowserPasswords.Login, at target: PasswordFillTarget) async throws
        -> Bool
    {
        guard holds(target), login.origin == target.origin else { return false }
        try await reserve(target)
        guard holds(target) else { return false }
        return try await web.callAsyncJavaScript(
            Self.passwordFillScript,
            arguments: ["origin": target.origin, "username": login.username, "password": password],
            in: target.frame, contentWorld: Self.world) as? Bool == true
    }

    /// Puts a made password in the "new password" fields of the form the user clicked in. Returns the username typed
    /// there ("" when there is none yet), or nil when the form took nothing.
    func fillStrong(_ password: String, at target: PasswordFillTarget) async throws -> String? {
        guard holds(target) else { return nil }
        try await reserve(target)
        guard holds(target) else { return nil }
        return try await web.callAsyncJavaScript(
            """
            \(LoginFormsJS.forms)
            const at = window.__kelpLogins?.at;
            const form = at && location.origin === origin && self.origin === origin && allSecure() && freshForm(at);
            if (!form) return null;
            (window.__kelpFilled ||= []).push(...form.fresh);
            put(form.fresh, password);
            return form.user?.value || '';
            """, arguments: ["origin": target.origin, "password": password], in: target.frame, contentWorld: Self.world)
            as? String
    }

    /// Only inspect the target's own document and return a boolean: a frame may have gone to another site since the
    /// list opened, so the site is checked here, in the document that gets the password. The page has no access to the
    /// script's arguments or JS prototypes. Its own input listeners are notified only after both values have been set.
    /// The form the user clicked in is the one meant; without a click there may be only one.
    private static let passwordFillScript = """
        \(LoginFormsJS.forms)
        if (!secure(location) || location.origin !== origin || self.origin !== origin) return false;
        if (!allSecure()) return false;
        const at = window.__kelpLogins?.at, around = at?.isConnected && formOf(at), clicked = around && signIn(around);
        const forms = clicked ? [clicked] : allForms().map(signIn).filter(f => f);
        if (forms.length !== 1) return false; // two sign-in forms: don't guess which one the person meant
        const {user, pw} = forms[0];
        (window.__kelpFilled ||= []).push(...[user, pw].filter(f => f));
        if (user) user.value = username;
        if (pw) pw.value = password;
        tell([user, pw].filter(f => f));
        return true;
        """
}
