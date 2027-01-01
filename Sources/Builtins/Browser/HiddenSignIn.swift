import Core
import CorePasswords
import Foundation
import KelpKit
import WebKit

/// A page of Kelp's own, shown nowhere, that signs in with a password an agent mustn't see. The agent's page never
/// holds the password: it opens once this one is gone, with the cookies and storage the site left in their shared
/// store. So nothing the agent may do there (a script, Back, the console) leads to a document that had it.
@MainActor
final class HiddenSignIn: NSObject, WKNavigationDelegate {
    private let web: WKWebView, origin: String, password: String
    /// Why it can't go on: a load that failed, or a form that would put the password in an address.
    private var stopped: RPCError?
    /// Whether the site may have the account `signUp` asked for, though it failed: the form was sent, and the site
    /// didn't say no in words. Nobody but Kelp knows that account's password.
    private(set) var mayHaveAccount = false
    /// Whether a form wasn't sent, as it would have put the password in an address.
    private var heldBack = false
    /// How long a form that stays on the page after it was sent may take to say something. Tests shorten it.
    static var patience: TimeInterval = 10
    /// Between two looks at the page: WebKit doesn't say when a form went or what a site answered. Tests shorten it.
    static var look = Duration.milliseconds(150)
    private static let limit: TimeInterval = 40   // of the daemon's wait, so the agent's page can still open in it
    private let end = Date().addingTimeInterval(limit)

    init(origin: String, password: String, in store: WKWebsiteDataStore) {
        (self.origin, self.password) = (origin, password)
        let setup = WKWebViewConfiguration.pooled()
        setup.websiteDataStore = store
        setup.applicationNameForUserAgent = BrowserTab.safariName
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 800), configuration: setup)
        super.init()
        web.navigationDelegate = self
    }

    func open(_ url: URL) async throws {
        web.load(URLRequest(url: url))
        try await until(20) { !self.web.isLoading }
        guard BrowserPasswords.origin(web.url) == origin else {
            let there = web.url?.host ?? "another page"
            throw RPCError.invalidParams(
                "Opened afresh, this address leads to \(there): kelp browser open the sign-in page itself, then try "
                    + "again."
            )
        }
    }

    /// Fills the site's sign-in form and sends it, in two steps where the site asks for the username first. Then types
    /// the code of a two-step login, when there is one (`code`).
    func signIn(as username: String, code: OneTimeCode? = nil) async throws {
        let values: [String: Any] = ["username": username, "password": password]
        guard let first = try await fill(Self.signInJS, values.merging(["needsPassword": false]) { $1 }) else {
            throw RPCError.invalidParams(
                "No sign-in form that Kelp can fill on this page: kelp browser open the site's sign-in page, then try "
                    + "again.")
        }
        try await send()
        if first == "user" {
            guard try await fill(Self.signInJS, values.merging(["needsPassword": true]) { $1 }) != nil else {
                throw refusal(try await state()?.said)
            }
            try await send()
        }
        switch try await answer() {
        case .taken: if let code { try await enter(code) }
        case .signIn(let said), .refused(let said): throw refusal(said)   // it asks again
        }
    }

    /// Types the code where the site asks for it, and sends it. A site that doesn't ask has signed in already.
    /// Limit: asked on another address (`login.` after `www.`), the code isn't typed, and the agent's page asks for it.
    private func enter(_ code: OneTimeCode) async throws {
        guard try await fill("return codeFields().length ? 'code' : null;", [:]) != nil else { return }
        while code.left(at: .now) < 3 { try await pause() }   // it would be old when it arrives
        guard try await fill(Self.codeJS, ["code": code.code(at: .now)]) != nil else { return }
        // Many pages send themselves at the last digit. Sent again, the code is one that was used.
        for _ in 0..<10 { try await pause() }
        if !web.isLoading, try await script(Self.start + "return codeFields().length > 0;")?.bool == true {
            try await send()
        }
        switch try await answer(toCode: true) {
        case .taken: return
        case .signIn(let said), .refused(let said): throw refusal(said)
        }
    }

    /// Fills the site's sign-up form with what the agent had typed in it (`typed`), the username and the password, and
    /// sends it. A site that then asks to sign in with the new account gets that too.
    func signUp(as username: String, typed: [[String: Any]]) async throws {
        let values: [String: Any] = ["username": username, "password": password, "typed": typed]
        guard try await fill(Self.signUpJS, values) != nil else {
            throw RPCError.invalidParams("The sign-up form isn't there when the page opens afresh.")
        }
        mayHaveAccount = true
        let answer: Answer
        do {
            try await send()
            answer = try await self.answer()
        } catch {
            mayHaveAccount = !heldBack
            throw error
        }
        switch answer {
        case .taken: return
        case .signIn: try await signIn(as: username)
        case .refused(let said):
            mayHaveAccount = said == nil
            throw refusal(said)
        }
    }

    /// Where the site led, and what it keeps for this window alone, which the agent's page gets.
    func left() async throws -> (url: URL?, session: [String: String]) {
        var kept: [String: String] = [:]
        if case .object(let all) = try await script("return Object.fromEntries(Object.entries(sessionStorage));") {
            kept = all.compactMapValues(\.string)
        }
        let url = web.url.flatMap { holdsPassword($0) ? nil : $0 }
        return (url, kept.filter { !$0.value.contains(password) })
    }

    /// Ends the page with its process, so nothing that had the password runs on beside the agent's page.
    func close() {
        web.navigationDelegate = nil
        web.stopLoading()
        if let pid = BrowserTab.process(of: web) { kill(pid, SIGKILL) }
    }

    // MARK: steps

    /// What came of a form: it was taken, another document asks to sign in, or the form stays, with what it says.
    private enum Answer { case taken, signIn(String?), refused(String?) }

    private func refusal(_ said: String?) -> RPCError {
        let words = said.flatMap { $0.isEmpty || $0.contains(password) ? nil : " It says: \($0)" } ?? ""
        return RPCError.refused("The site didn't take it.\(words)")
    }

    /// Runs `form`'s script until it found its form and filled it, as a page may draw it late.
    private func fill(_ form: String, _ values: [String: Any]) async throws -> String? {
        var filled: String?
        let late = Date().addingTimeInterval(Self.patience)
        while filled == nil, Date() < min(late, end) {
            if let stopped { throw stopped }
            if !web.isLoading { filled = try await script(Self.start + form, values)?.string }
            if filled == nil { try await pause() }
        }
        return filled
    }

    private func send() async throws {
        _ = try await script(Self.sendJS)
        if let stopped { throw stopped }
    }

    /// Waits until the site took what was sent (it asks for no password any more, nor for the code that was sent) or
    /// refused it.
    private func answer(toCode: Bool = false) async throws -> Answer {
        let sent = Date()
        var gone = 0, asked = 0
        while Date() < end {
            try await pause()
            if let stopped { throw stopped }
            guard !web.isLoading, let now = try await state(toCode) else {
                (gone, asked) = (0, 0)
                continue
            }
            // Gone for a moment isn't taken: a page may show a spinner where the form was.
            (gone, asked) = now.asks ? (0, asked + 1) : (gone + 1, 0)
            if gone >= 4 { return .taken }
            if asked >= 4, !now.same { return now.signIn ? .signIn(now.said) : .refused(now.said) }
            if now.same, Date().timeIntervalSince(sent) > Self.patience { return .refused(now.said) }
        }
        throw RPCError.internalError("The site didn't answer in time: look at the page before trying again.")
    }

    /// Whether the page asks for a password, in the document that was sent or a later one, and what it says is wrong.
    private func state(
        _ sentCode: Bool = false
    ) async throws -> (asks: Bool, same: Bool, signIn: Bool, said: String?)? {
        guard let now = try await script(LoginFormsJS.forms + Self.stateJS, ["sentCode": sentCode]), now != .null
        else { return nil }
        return (now["asks"]?.bool == true, now["same"]?.bool == true, now["signIn"]?.bool == true, now["said"]?.string)
    }

    private func pause() async throws { try await Task.sleep(for: Self.look) }

    /// nil when the script can't say: between two documents, or on a page of another site where it doesn't apply.
    private func script(_ body: String, _ values: [String: Any] = [:]) async throws -> JSONValue? {
        let said: String? = await withCheckedContinuation { waiting in
            web.callAsyncJavaScript(
                "window.__kelpAnywhere = true;\nreturn JSON.stringify(await (async () => {\(body)\n})() ?? null);",
                arguments: values.merging(["origin": origin]) { $1 }, in: nil, in: BrowserTab.world
            ) { answer in
                guard case .success(let text) = answer else { return waiting.resume(returning: nil) }
                waiting.resume(returning: text as? String)
            }
        }
        return try said.map { try JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
    }

    private func until(_ seconds: TimeInterval, _ holds: () -> Bool) async throws {
        let late = Date().addingTimeInterval(seconds)
        while !holds() {
            guard Date() < late else { throw RPCError.internalError("The page didn't open in \(Int(seconds)) s.") }
            try await pause()
        }
        if let stopped { throw stopped }
    }

    // MARK: the page's loads

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, holdsPassword(url) else { return .allow }
        heldBack = true
        stopped = RPCError.refused(
            "This form would put the password in the page's address, so Kelp didn't send it. The user can sign in "
                + "themselves: kelp browser ask.")
        return .cancel
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let error = error as NSError
        guard error.domain != NSURLErrorDomain || error.code != NSURLErrorCancelled, error.code != 102 else { return }
        stopped = stopped ?? RPCError.internalError("The page didn't open: \(error.localizedDescription)")
    }

    private func holdsPassword(_ url: URL) -> Bool {
        let words = [url.query(percentEncoded: true), url.fragment(percentEncoded: true)].compactMap { $0 }
        return words.contains { word in
            [word, word.replacingOccurrences(of: "+", with: " ")].contains {
                $0.contains(password) || $0.removingPercentEncoding?.contains(password) == true
            }
        }
    }

    // MARK: scripts

    private static let start = """
        \(LoginFormsJS.forms)
        if (window !== window.top || !secure(location) || location.origin !== origin) return null;
        """
    private static let signInJS = """
        const found = allForms().map(form => [form, signIn(form)]).filter(([, f]) => f);
        if (found.length !== 1) return null;
        const [form, {user, pw}] = found[0];
        if (needsPassword && !pw) return null;
        if (user) user.value = username;
        if (pw) pw.value = password;
        tell([user, pw].filter(f => f));
        window.__kelpForm = form;
        return pw ? 'all' : 'user';
        """
    private static let signUpJS = """
        const form = signUpForm();
        if (!form) return null;
        const {fresh, user} = form, controls = others(formOf(fresh[0]));
        for (const {key, value, on} of typed) {
          const field = controls.find(e => keyOf(e) === key);
          if (!field) continue;
          if (['checkbox', 'radio'].includes(field.type)) { if (field.checked !== on) field.click(); }
          else put([field], value);
        }
        if (user && !controls.some(e => e.value === username)) put([user], username);
        put(fresh, password);
        window.__kelpForm = formOf(fresh[0]);
        return 'all';
        """
    private static let codeJS = """
        const fields = codeFields();
        if (!fields.length) return null;
        window.__kelpForm = fields[0].form || {send: boxOf(fields[0])?.send, elements: []};
        if (fields.length === 1) put(fields, code); else fields.forEach((field, i) => put([field], code[i] || ''));
        return 'code';
        """
    /// Sends the form as Return in it does: with its first button.
    private static let sendJS = """
        \(LoginFormsJS.forms)
        const form = window.__kelpForm, button = sender(form);
        for (let i = 0; button?.disabled && i < 20; i++) await new Promise(r => setTimeout(r, 100));
        setTimeout(() => button ? button.click() : form.requestSubmit?.(), 0);
        return true;
        """
    private static let stateJS = """
        const wrong = '[role=alert], [aria-live]:not([aria-live=off]), [class*=error i], [class*=alert i]';
        const said = [...document.querySelectorAll(wrong)].filter(shown).map(e => e.innerText.trim()).find(t => t);
        return {
          asks: [...document.querySelectorAll('input[type=password]')].some(shown) ||
            sentCode && codeFields().length > 0,
          same: !!window.__kelpForm, signIn: allForms().some(signIn),
          said: said ? said.replace(/\\s+/g, ' ').slice(0, 200) : null
        };
        """
}
