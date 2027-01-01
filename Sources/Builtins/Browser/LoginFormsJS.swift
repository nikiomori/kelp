import Core
import CorePasswords

/// The scripts that find a page's login forms. They run in Kelp's world, where the page can't see or change them, and
/// look at the document they run in only: the page's own, or that of a frame in it.
/// Fields without a `<form>` count as one when they share a box with the button that sends them.
/// Limit: forms in a shadow root aren't found, nor those in a frame without an address of its own (`srcdoc`).
enum LoginFormsJS {
    static let handler = "kelpLogins"

    /// What a form is for: `signIn(form)` gives its username and password fields, `freshForm(field)` the fields of a
    /// new password. Both are strict, because what they give is filled in.
    static let forms = #"""
        // Where Kelp keeps passwords (`BrowserPasswords.origin`): https, or a dev server on this Mac over http.
        const loopback = host => ['localhost', '127.0.0.1', '0.0.0.0', '[::1]'].includes(host) ||
          host.endsWith('.localhost');
        const secure = url => url.protocol === 'https:' || url.protocol === 'http:' && loopback(url.hostname);
        const sameSite = raw => {
          try {
            const url = new URL(raw || location.href, document.baseURI);
            return secure(url) && url.origin === location.origin;
          } catch { return false; }
        };
        // A frame's password is no safer than the pages around it.
        const allSecure = () => [...location.ancestorOrigins].every(o => secure(new URL(o)));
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
        const secret = e => e.type === 'password' || !!window.__kelpSecrets?.has(e);
        // Fields that stand in no <form>, as a page's own script may send them: the smallest box with the password, the
        // button after it and the username before it. It answers like a form, with what of it shows.
        const pressable = 'button, input[type=submit], input[type=button], input[type=image], [role=button]';
        const aside = /show|hide|toggle|reveal|visib|forgot|lost|показ|скры|забыл/i;
        const wordsOn = b => (b.textContent.trim() || b.value || b.getAttribute('aria-label') || '').trim();
        const isAfter = (a, b) => !!(a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING);
        const boxes = window.__kelpBoxes ||= new WeakMap();
        const boxOf = field => {
          let least = null;
          for (let box = field.parentElement; box; box = box.parentElement) {
            const send = [...box.querySelectorAll(pressable)]
              .find(b => !b.form && isAfter(field, b) && shown(b) && wordsOn(b) && !aside.test(wordsOn(b)));
            if (!send) continue;
            const found = {box, send};
            if ([...box.querySelectorAll('input')].some(e => !e.form && isAfter(e, field) && account(e) && shown(e)))
              return found;
            least ||= found;
          }
          return least;
        };
        const looseForms = () => {
          const fields = [...document.querySelectorAll('input')].filter(e => !e.form && shown(e));
          const passwords = fields.filter(secret);
          const seeds = passwords.length ? passwords : fields.filter(e => /\busername\b/i.test(e.autocomplete));
          const found = new Set();
          for (const {box, send} of seeds.map(boxOf).filter(b => b)) {
            if (!boxes.has(box)) boxes.set(box, {
              box, id: '', getAttribute: () => null, querySelectorAll: s => box.querySelectorAll(s),
              get elements() {
                return [...box.querySelectorAll('input, select, textarea, ' + pressable)]
                  .filter(e => !e.form && (e === this.send || !e.matches(pressable) && shown(e)));
              }
            });
            boxes.get(box).send = send;
            found.add(boxes.get(box));
          }
          return [...found];
        };
        const allForms = () => [...document.forms, ...looseForms()];
        const formOf = e => e.form || looseForms().find(f => f.elements.includes(e)) || null;
        const sender = form => form.send || [...form.elements].find(e => e.type === 'submit');
        const inputs = form => [...form.elements].filter(e => e instanceof HTMLInputElement);
        // Whether the form, or the page when it is the only form there, speaks of a new account or password.
        const signsUp = (form, pw) => {
          if (allForms().length === 1 && (signup(document.title) ||
              [...document.querySelectorAll('h1')].some(h => signup(h.textContent)))) return true;
          const signals = [location.pathname, form.getAttribute('action'), form.id, form.getAttribute('name'),
            form.getAttribute('aria-label'), ...hint(pw)];
          for (const e of form.elements) {
            if (e.type === 'submit' || e === form.send)
              signals.push(e.textContent, e.value, e.getAttribute('formaction'));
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
          const form = formOf(field);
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
          const found = allForms().map(form => inputs(form).map(freshForm).find(f => f)).filter(f => f);
          const form = found.length === 1 ? found[0] : null;
          const short = f => f.maxLength >= 0 && f.maxLength < \#(BrowserPasswords.strongLength);
          return form?.fresh.some(short) ? null : form;
        };
        // Where the page asks for the code of a two-step login: one field that says so, or a box for each digit.
        // Limit: a field that only the text around it explains isn't found.
        const codeHint = new RegExp('one[\\s_-]*time|(^|[^a-z])(t?otp|2fa|mfa)([^a-z]|$)|^(code|token|код)$|' +
          '(verif\\w*|auth\\w*|security|login|two[\\s_-]*(step|factor))[\\s_-]*(code|token)|код подтвержд', 'i');
        const otherCode = /zip|post|promo|coupon|country|gift|area|recovery|backup/i;
        const codeFields = () => {
          const all = [...document.querySelectorAll('input')].filter(e =>
            ['text', 'tel', 'number'].includes(e.type) && editable(e) && (!e.form || sendsHere(e.form)));
          const digits = all.filter(e => e.maxLength === 1);
          if (digits.length >= 6 && digits.length <= 8) return digits;
          const named = all.filter(e => /\bone-time-code\b/i.test(e.autocomplete) ||
            hinted(e, codeHint) && !hinted(e, otherCode));
          return named.length === 1 ? named : [];
        };
        // What else a form asks for, and what names a field there when the page opens afresh.
        const others = form => [...form.elements].filter(e => e.matches('input, select, textarea') &&
          !/^(password|hidden|submit|button|image|reset|file)$/.test(e.type));
        const keyOf = e => [e.type, e.name || e.id || [...formOf(e).elements].indexOf(e),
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
        (() => { if (window.__kelpLogins) return;
        \(forms)
        const framed = window !== window.top;
        if (framed && (!secure(location) || !allSecure())) return;
        const post = d => window.webkit.messageHandlers.\(handler).postMessage(d);
        const secrets = window.__kelpSecrets = new WeakSet();   // password fields, also while the page shows their text
        let listed = null, watching = 0, pointer = null;
        const close = () => { if (listed) { listed = null; post({close: true}); } };
        const offer = el => {
          if (framed && !pointer) return false;   // only a click says where on the screen the frame is
          const around = formOf(el), form = around && signIn(around), fresh = !form && freshForm(el);
          if (form ? el !== form.user && el !== form.pw : !fresh) return false;
          if (fresh && fresh.fresh.some(f => f.maxLength >= 0 && f.maxLength < \(BrowserPasswords.strongLength)))
            return false;
          const box = el.getBoundingClientRect();
          listed = kelp.at = el;
          const place = {x: box.x, y: box.y, w: box.width, h: box.height, ...(framed ? pointer : {})};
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
        const pressed = button =>
          sent(button.form || looseForms().find(f => f.box.contains(button) && !aside.test(wordsOn(button))));
        const refuse = () => {
          if (!watching) return;
          clearInterval(watching);
          watching = 0;
          post({refused: true});
        };
        const kelp = window.__kelpLogins = {
          at: null, offer, sent, pressed,
          asks: () => [...document.querySelectorAll('input')].some(e => secret(e) && shown(e))
        };
        const person = (type, f) => addEventListener(type, e => { if (e.isTrusted) f(e.composedPath()[0], e); }, true);
        person('focusin', el => { if (el.type === 'password') secrets.add(el); });
        person('click', (el, e) => {
          if (el instanceof HTMLInputElement && !el.value) {
            pointer = e.detail ? {atX: e.clientX, atY: e.clientY, screenX: e.screenX, screenY: e.screenY} : null;
            offer(el);
            pointer = null;
          }
          const button = el.closest?.(pressable);
          if (button) pressed(button); else if (el.closest?.('a[href]')) refuse();   // "Forgot password?"
        });
        person('keydown', (el, e) => {
          if (!(el instanceof HTMLInputElement)) return;
          if (e.key === 'ArrowDown' && offer(el)) e.preventDefault();
          if (e.key === 'Enter' && !e.isComposing) sent(formOf(el));
        });
        person('submit', form => sent(form));
        person('input', el => { if (secrets.has(el)) refuse(); });   // typed again: the last one was wrong
        person('change', el => {
          if (!(el instanceof HTMLInputElement) || !account(el)) return;
          const form = formOf(el);
          post({name: el.value, here: !!form && !!kelp.at && form === formOf(kelp.at)});   // the list's
        });
        addEventListener('scroll', e => {
          if (listed && e.target.contains?.(listed)) close();
          else if (document.activeElement instanceof HTMLIFrameElement) post({close: true});   // its list may be open
        }, true);
        addEventListener('blur', e => { if (e.target === listed || e.target === window) close(); }, true);
        addEventListener('resize', close);
        if (!framed) return;
        // Kelp isn't told when a frame goes to another page or is taken away, as it is of the page itself.
        post({came: true});
        addEventListener('load', () => post({came: true, asks: kelp.asks()}));
        addEventListener('pagehide', () => { close(); if (watching) post({left: true}); });
        })();
        """
}
