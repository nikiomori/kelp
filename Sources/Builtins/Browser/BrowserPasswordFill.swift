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
        let store = web.configuration.websiteDataStore
        guard !agent, drive == nil, !giving.hadAgent, loginSite == nil, !openedByPage, store.isPersistent,
            !web.isLoading,
            let origin = BrowserPasswords.origin(web.url)
        else { return nil }
        return PasswordFillTarget(origin: origin, store: store.identifier)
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
            guard passwordFillTarget == target, login.origin == target.origin else { return }
            let password = try await passwords.password(for: login)
            guard sender.window != nil else { return }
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
            in: nil, contentWorld: .defaultClient) as? Bool == true
    }

    /// Only inspect the main document and return a boolean. The page has no access to the script's arguments or
    /// JS prototypes. Its own input listeners are notified only after both values have been set.
    private static let passwordFillScript = #"""
        if (window !== window.top || location.protocol !== 'https:' ||
            location.origin !== origin || self.origin !== origin) return false;
        const sameSite = raw => {
          try {
            const url = new URL(raw || location.href, document.baseURI);
            return url.protocol === 'https:' && url.origin === origin;
          } catch { return false; }
        };
        const editable = e => {
          if (e.matches(':disabled, [readonly]') ||
              e.closest('[hidden], [inert], [aria-hidden="true" i]')) return false;
          const box = e.getBoundingClientRect();
          if (!box.width || !box.height || getComputedStyle(e).visibility !== 'visible') return false;
          for (let p = e; p; p = p.parentElement) if (getComputedStyle(p).opacity === '0') return false;
          const left = Math.max(0, box.left), right = Math.min(innerWidth, box.right);
          const top = Math.max(0, box.top), bottom = Math.min(innerHeight, box.bottom);
          return left < right && top < bottom &&
            document.elementFromPoint((left + right) / 2, (top + bottom) / 2) === e;
        };
        const hint = e => [e.id, e.name, e.placeholder, e.getAttribute('aria-label'),
          ...Array.from(e.labels || [], l => l.textContent)];
        const accountHint =
          /user[\s_-]*name|e[\s_-]*mail|^(user|login|account|логин|имя пользователя|(?:электронная )?почта)$/i;
        const account = e => {
          if (!['text', 'email'].includes(e.type)) return false;
          if (/\b(username|email)\b/i.test(e.autocomplete)) return true;
          if (e.autocomplete && !/^(on|off)$/i.test(e.autocomplete)) return false;
          return e.type === 'email' || hint(e).some(s => accountHint.test((s || '').trim()));
        };
        const signup = text =>
          /sign[\s_-]*up|regist(?:er|ration)|create[\s_-]*(?:an?[\s_-]*)?account/i.test(text) ||
          /(?:new|confirm|repeat|reset|change)[\s_-]*(?:your[\s_-]*)?(?:pass|pwd)/i.test(text);
        const overrides = [...document.querySelectorAll('[formaction]')];
        let chosen;
        for (const form of document.forms) {
          const action = form.getAttribute('action');
          if (!sameSite(action) ||
              overrides.some(s => s.form === form && !sameSite(s.getAttribute('formaction')))) continue;
          const fields = [...form.elements], inputs = fields.filter(e => e instanceof HTMLInputElement);
          if (document.forms.length === 1 && (signup(document.title) ||
              [...document.querySelectorAll('h1')].some(h => signup(h.textContent)))) continue;
          const passwords = inputs.filter(e => e.type === 'password');
          if (passwords.length !== 1 || inputs.some(e => /\bnew-password\b/i.test(e.autocomplete))) continue;
          const pw = passwords[0];
          if (!editable(pw) ||
              (pw.autocomplete && !/(^|\s)(on|off|current-password)(\s|$)/i.test(pw.autocomplete))) continue;
          const signals = [location.pathname, action, form.id, form.getAttribute('name'),
            form.getAttribute('aria-label'), ...hint(pw)];
          for (const e of fields) {
            if (e.type === 'submit') signals.push(e.textContent, e.value, e.getAttribute('formaction'));
          }
          for (const e of form.querySelectorAll('legend,h1,h2,h3')) signals.push(e.textContent);
          if (signals.some(signup)) continue;
          const users = inputs.filter(account);
          // A plain sign-in form may have one unnamed text field immediately before the password.
          const before = inputs[inputs.indexOf(pw) - 1];
          if (!users.length && before?.type === 'text' && editable(before) && !before.autocomplete &&
              !hint(before).some(s => s?.trim()) && inputs.filter(e => e.type === 'text' && editable(e)).length === 1)
            users.push(before);
          if (users.length > 1 || (users.length && !editable(users[0]))) continue;
          if (!users.length && inputs.some(e => ['text', 'email', 'tel'].includes(e.type) && editable(e))) continue;
          if (chosen) return false; // two sign-in forms: don't guess which one the person meant
          chosen = { user: users[0], pw };
        }
        if (!chosen) return false;
        const {user, pw} = chosen;
        if (user) user.value = username;
        pw.value = password;
        for (const field of user ? [user, pw] : [pw]) {
          field.dispatchEvent(new Event('input', {bubbles: true, composed: true}));
          field.dispatchEvent(new Event('change', {bubbles: true}));
        }
        return true;
        """#
}
