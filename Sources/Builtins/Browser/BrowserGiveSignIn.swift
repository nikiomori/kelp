// A page the user gave while a password Kelp filled in is still on it: the agent gets it once they are signed in.
import Core
import KelpKit
import WebKit

extension BrowserTab {
    /// What still shows of a sign-in on the page. `filled`: the form Kelp put a password in, or another password field
    /// beside it. `form`: a sign-in form that Kelp hasn't filled, as after a wrong password.
    enum SignInShown: String { case filled, form }

    /// Looks at the page's own document, and at the frame Kelp filled last when it was one.
    func signInShown() async -> SignInShown? {
        func look(in frame: WKFrameInfo?) async throws -> SignInShown? {
            let shown = try await web.callAsyncJavaScript(
                Self.signInShownJS, arguments: [:], in: frame, contentWorld: Self.world)
            return (shown as? String).flatMap(SignInShown.init)
        }
        do {
            if let shown = try await look(in: nil) { return shown }
        } catch {
            return .filled   // a page that can't be asked is taken to hold the password
        }
        guard let filledFrame else { return nil }
        do { return try await look(in: filledFrame) } catch { return nil }   // the frame is gone, and its form with it
    }

    /// Whether the password Kelp filled in shows on the page: in its field, or as text once the page turned the field
    /// into one.
    func showsFilledPassword() async -> Bool {
        guard usedSavedPassword else { return false }
        return await signInShown() == .filled
    }

    /// How long between two looks at whether the sign-in is over. Tests set it.
    static var signInPause = Duration.milliseconds(300)

    /// Keeps the page from the chat until the sign-in on it is over. Nothing of the agent's is in the page meanwhile,
    /// so Kelp goes on filling in passwords there.
    func waitForSignIn() {
        endDrive()   // the chat had the page, and the password came back on it, as after Back
        giving.signingIn = true
        listGiven()
        giving.waits?.cancel()
        giving.waits = Task { [weak self] in
            // A page may show a spinner between two forms, so the sign-in is over once three looks found none. Where
            // the first look finds none, it was over before.
            var without = 2, says = false
            while let over = await self?.signInIsOver(), !Task.isCancelled {
                without = over ? without + 1 : 0
                if without == 3 { break }
                if !says { self?.showAgentBar() }
                says = true
                try await Task.sleep(for: Self.signInPause)   // ends here when the page is taken back
            }
            if !Task.isCancelled { self?.signedIn() }
        }
    }

    private func signInIsOver() async -> Bool {
        guard strayed == nil else { return false }
        return await signInShown() == nil && !web.isLoading
    }

    private func signedIn() {
        giving.signingIn = false
        if logins.sent != nil { logins.took() }   // on a page that changed in place it may not have said so yet
        startDrive()
    }

    /// `__kelpFilled` is there from the moment Kelp fills a password in until the document goes
    /// (`passwordFillScript`), also when the user comes back to it. Beside it any password field counts. In another
    /// document only a sign-in does: the user may give a page where a password is changed.
    private static let signInShownJS = """
        \(LoginFormsJS.forms)
        const filled = window.__kelpFilled;
        if (filled) {
          const left = filled.some(e => shown(e) && e.value) ||
            [...document.querySelectorAll('input')].some(e => secret(e) && shown(e));
          return left ? 'filled' : null;
        }
        const asks = form => {
          const pws = inputs(form).filter(e => secret(e) && shown(e));
          return pws.length === 1 && !/\\bnew-password\\b/i.test(pws[0].autocomplete) && !signsUp(form, pws[0]);
        };
        return allForms().some(asks) ? 'form' : null;
        """
}
