import Core

/// The scripts that find a page's login forms. They run in Kelp's world, where the page can't see or change them, and
/// look at the main document only.
/// Limit: fields outside a `<form>`, and forms in a frame, aren't found.
enum LoginFormsJS {
    static let handler = "kelpLogins"

    /// What a form is for: `signIn(form)` gives its username and password fields, `freshForm(field)` the fields of a
    /// new password. Both are strict, because what they give is filled in.
    static let forms = #"""
        const sameSite = raw => {
          try {
            const url = new URL(raw || location.href, document.baseURI);
            return url.protocol === 'https:' && url.origin === location.origin;
          } catch { return false; }
        };
        const overrides = form => [...document.querySelectorAll('[formaction]')].filter(s => s.form === form);
        const sendsHere = form => sameSite(form.getAttribute('action')) &&
          overrides(form).every(s => sameSite(s.getAttribute('formaction')));
        const shown = e => {
          const box = e.getBoundingClientRect();
          if (!e.isConnected || !box.width || !box.height || getComputedStyle(e).visibility !== 'visible') return false;
          for (let p = e; p; p = p.parentElement) if (getComputedStyle(p).opacity === '0') return false;
          return true;
        };
        const editable = e => {
          if (e.matches(':disabled, [readonly]') ||
              e.closest('[hidden], [inert], [aria-hidden="true" i]') || !shown(e)) return false;
          if (window.__kelpAnywhere) return true;   // nobody clicks there: below the fold or under a cookie notice too
          const box = e.getBoundingClientRect();
          const left = Math.max(0, box.left), right = Math.min(innerWidth, box.right);
          const top = Math.max(0, box.top), bottom = Math.min(innerHeight, box.bottom);
          return left < right && top < bottom &&
            document.elementFromPoint((left + right) / 2, (top + bottom) / 2) === e;
        };
        const hint = e => [e.id, e.name, e.placeholder, e.getAttribute('aria-label'),
          ...Array.from(e.labels || [], l => l.textContent)];
        const hinted = (e, words) => hint(e).some(s => words.test((s || '').trim()));
        const accountHint =
          /user[\s_-]*name|e[\s_-]*mail|^(user|login|account|логин|имя пользователя|(?:электронная )?почта)$/i;
        const account = e => {
          if (!['text', 'email'].includes(e.type)) return false;
          if (/\b(username|email)\b/i.test(e.autocomplete)) return true;
          if (e.autocomplete && !/^(on|off)$/i.test(e.autocomplete)) return false;
          return e.type === 'email' || hinted(e, accountHint);
        };
        const signup = text =>
          /sign[\s_-]*up|regist(?:er|ration)|create[\s_-]*(?:an?[\s_-]*)?account/i.test(text) ||
          /(?:new|confirm|repeat|reset|change)[\s_-]*(?:your[\s_-]*)?(?:pass|pwd)/i.test(text);
        const inputs = form => [...form.elements].filter(e => e instanceof HTMLInputElement);
        // Whether the form, or the page when it is the only form there, speaks of a new account or password.
        const signsUp = (form, pw) => {
          if (document.forms.length === 1 && (signup(document.title) ||
              [...document.querySelectorAll('h1')].some(h => signup(h.textContent)))) return true;
          const signals = [location.pathname, form.getAttribute('action'), form.id, form.getAttribute('name'),
            form.getAttribute('aria-label'), ...hint(pw)];
          for (const e of form.elements) {
            if (e.type === 'submit') signals.push(e.textContent, e.value, e.getAttribute('formaction'));
          }
          for (const e of form.querySelectorAll('legend,h1,h2,h3')) signals.push(e.textContent);
          return signals.some(s => signup(s || ''));
        };
        const signIn = form => {
          if (!sendsHere(form)) return null;
          const all = inputs(form), passwords = all.filter(e => e.type === 'password'), users = all.filter(account);
          if (all.some(e => /\bnew-password\b/i.test(e.autocomplete))) return null;
          // The first of two steps: only the username, which the page says it is.
          if (!passwords.some(editable) && users.length === 1 && /\busername\b/i.test(users[0].autocomplete) &&
              editable(users[0]) && !signsUp(form, users[0])) return {user: users[0]};
          if (passwords.length !== 1) return null;
          const pw = passwords[0];
          if (!editable(pw) || signsUp(form, pw) ||
              (pw.autocomplete && !/(^|\s)(on|off|current-password)(\s|$)/i.test(pw.autocomplete))) return null;
          // A plain sign-in form may have one unnamed text field immediately before the password.
          const before = all[all.indexOf(pw) - 1];
          if (!users.length && before?.type === 'text' && editable(before) && !before.autocomplete &&
              !hint(before).some(s => s?.trim()) && all.filter(e => e.type === 'text' && editable(e)).length === 1)
            users.push(before);
          if (users.length > 1 || (users.length && !editable(users[0]))) return null;
          if (!users.length && all.some(e => ['text', 'email', 'tel'].includes(e.type) && editable(e))) return null;
          return {user: users[0], pw};
        };
        // The password a form asks for before a new one.
        const asksCurrent = (e, passwords) => {
          if (/\bcurrent-password\b/i.test(e.autocomplete)) return true;
          if (/\bnew-password\b/i.test(e.autocomplete) || e !== passwords[0]) return false;
          return passwords.length === 3 || hinted(e, /current|old|existing|текущ|стар/i) || passwords.length === 2 &&
            hinted(passwords[1], /\bnew|нов/i) && !hinted(passwords[1], /confirm|repeat|again|повтор|подтвер/i) &&
            !hinted(e, /\bnew|нов/i);
        };
        const freshForm = field => {
          const form = field.form;
          if (!form || field.type !== 'password' || !sendsHere(form)) return null;
          const all = inputs(form), passwords = all.filter(e => e.type === 'password' && shown(e));
          const fresh = passwords.filter(e => !asksCurrent(e, passwords));
          if (!fresh.includes(field) || !fresh.every(editable) || fresh.length > 2) return null;
          if (passwords.length === 1 && !/\bnew-password\b/i.test(field.autocomplete) && !signsUp(form, field))
            return null;
          return {fresh, user: all.find(e => account(e) && shown(e))};
        };
        // The page's one sign-up form, as `freshForm` gives it.
        const signUpForm = () => {
          const found = [...document.forms].map(form => inputs(form).map(freshForm).find(f => f)).filter(f => f);
          const form = found.length === 1 ? found[0] : null;
          const short = f => f.maxLength >= 0 && f.maxLength < \#(BrowserPasswords.strongLength);
          return form?.fresh.some(short) ? null : form;
        };
        // What else a form asks for, and what names a field there when the page opens afresh.
        const others = form => [...form.elements].filter(e => e.matches('input, select, textarea') &&
          !/^(password|hidden|submit|button|image|reset|file)$/.test(e.type));
        const keyOf = e => [e.type, e.name || e.id || [...e.form.elements].indexOf(e),
          e.type === 'radio' ? e.value : ''].join('/');
        const tell = fields => {
          for (const field of fields) {
            field.dispatchEvent(new Event('input', {bubbles: true, composed: true}));
            field.dispatchEvent(new Event('change', {bubbles: true}));
          }
        };
        const put = (fields, value) => { for (const f of fields) f.value = value; tell(fields); };
        """#

    /// Watches the user, not the page: which login field they click, what they send, and whether the site took it. Only
    /// events a person made count, so a page can't open Kelp's list or have a password saved.
    static let watch = """
        (() => { if (window !== window.top || window.__kelpLogins) return;
        \(forms)
        const post = d => window.webkit.messageHandlers.\(handler).postMessage({origin: location.origin, ...d});
        const secrets = new WeakSet();   // password fields, also while the page shows their text
        const secret = e => e.type === 'password' || secrets.has(e);
        let listed = null, watching = 0;
        const close = () => { if (listed) { listed = null; post({close: true}); } };
        const offer = el => {
          const form = el.form && signIn(el.form), fresh = !form && freshForm(el);
          if (form ? el !== form.user && el !== form.pw : !fresh) return false;
          if (fresh && fresh.fresh.some(f => f.maxLength >= 0 && f.maxLength < \(BrowserPasswords.strongLength)))
            return false;
          const box = el.getBoundingClientRect();
          listed = kelp.at = el;
          const place = {x: box.x, y: box.y, w: box.width, h: box.height};
          post({list: form ? 'accounts' : 'strong', named: !!fresh?.user, ...place});
          return true;
        };
        // The user sent `form`: what they typed is kept until the site's answer shows whether it was right.
        const sent = form => {
          if (!form || !sendsHere(form)) return;
          const all = inputs(form), pws = all.filter(e => secret(e) && shown(e) && e.value);
          if (!pws.length) return;
          const [a, b] = pws, isFresh = e => /\\bnew-password\\b/i.test(e.autocomplete);
          const changes = pws.length > 2 || pws.length === 2 && a.value !== b.value;
          if (changes && isFresh(a)) return;   // the new password and its repeat differ
          const pw = changes ? b : a, fresh = pws.length > 1 || isFresh(pw) || signsUp(form, pw);
          const before = all[all.indexOf(a) - 1];
          const user = all.find(e => account(e) && e.value) ||
            (['text', 'email', 'tel'].includes(before?.type) && before.value ? before : null);
          post({sent: true, name: user?.value || '', password: pw.value, current: changes ? a.value : null});
          let away = 0, left = 75;
          clearInterval(watching);
          watching = setInterval(() => {
            // Gone for a moment isn't taken: a page may show a spinner where the form was.
            away = kelp.asks() && !(fresh && !pw.value) ? 0 : away + 1;
            if (away < 3 && --left > 0) return;
            clearInterval(watching);
            watching = 0;
            post(away < 3 ? {refused: true} : {taken: true});
          }, 400);
        };
        const refuse = () => {
          if (!watching) return;
          clearInterval(watching);
          watching = 0;
          post({refused: true});
        };
        const kelp = window.__kelpLogins = {
          at: null, offer, sent,
          asks: () => [...document.querySelectorAll('input')].some(e => secret(e) && shown(e))
        };
        const person = (type, f) => addEventListener(type, e => { if (e.isTrusted) f(e.composedPath()[0], e); }, true);
        person('focusin', el => { if (el.type === 'password') secrets.add(el); });
        person('click', el => {
          if (el instanceof HTMLInputElement && !el.value) offer(el);
          const button = el.closest?.('button, input[type=submit], input[type=button], input[type=image]');
          if (button) sent(button.form); else if (el.closest?.('a[href]')) refuse();   // "Forgot password?"
        });
        person('keydown', (el, e) => {
          if (!(el instanceof HTMLInputElement)) return;
          if (e.key === 'ArrowDown' && offer(el)) e.preventDefault();
          if (e.key === 'Enter' && !e.isComposing) sent(el.form);
        });
        person('submit', form => sent(form));
        person('input', el => { if (secrets.has(el)) refuse(); });   // typed again: the last one was wrong
        person('change', el => {
          if (!(el instanceof HTMLInputElement) || !account(el)) return;
          post({name: el.value, here: !!el.form && el.form === kelp.at?.form});   // in the form Kelp's list was for
        });
        addEventListener('scroll', e => { if (listed && e.target.contains?.(listed)) close(); }, true);
        addEventListener('blur', e => { if (e.target === listed || e.target === window) close(); }, true);
        addEventListener('resize', close);
        })();
        """
}
