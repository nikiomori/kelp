import Core
import KelpKit

extension Builtins {
    /// The `kelp browser` skill for agents. It is always written; which chats get it is the daemon's decision
    /// (Settings' In Web Projects / Always / Never, and each project's own choice).
    static let browserSkill = SkillSpec(
        name: "kelp-browser",
        description:
            "Use when you need to see or try a web page — the app you're building on its dev server, a form, a page's "
            + "text — in Kelp, the IDE this session runs in: open it, a small picture over your chat for the user to "
            + "watch, read it, click, type, run JavaScript, take a screenshot, read its console and requests, sign in with the accounts Kelp "
            + "keeps or make a test account. Done with kelp browser, not a headless browser.",
        body: """
            # Using a web page in Kelp

            This session runs inside Kelp and the `kelp` CLI is on PATH. `kelp browser` drives a page of your own:
            the user sees every step in a small picture over your chat, and a click opens the page over it. It never
            opens by itself: when they have to do something there, `kelp browser ask` them. It's Safari's engine
            (WebKit), in Kelp's window. To only read a public page, an API or docs, fetch it (curl, your fetch tool):
            the browser is for using a page, one its script draws, your dev server.

            When you tell the user something you read on a web page, link your words to the place that says it:
            `[free up to 1,000 requests](https://site.example/pricing#:~:text=1%2C000%20requests%20a%20day)`. The text
            is a few words exactly as the page has them, percent-encoded (`-` and `,` too: `%2D`, `%2C`). A click shows
            the page beside you with those words lit, so the user can check it.

            - `kelp browser open localhost:3000` — opens the page (or takes your page there) and prints, once it loaded,
              `page "Title" url` and its first lines with their refs (no snapshot needed after it) (`failed:` says why
              it didn't load); `reload` and `back` too. The page has cookies and storage of its own, so you start logged
              out. When a site needs the user's login (their X feed, their Notion), open it with `--shared`: Kelp asks
              them once on your row, and a site they allowed opens with their login by itself after that, with plain
              `open` too. There you stay on that site; if it asks to sign in, `kelp browser ask "Sign in to x.com"`:
              never type their password, and after a Deny don't ask again in this task. Every other command drives a
              page you opened: the user's own tabs aren't yours.
            - `kelp browser login` — on a site's sign-in page: the accounts you may use there, numbered. `login 1`, or
              its username, signs your page in: Kelp types the password itself, you never see it, and prints where you
              are. Where you may use none yet, Kelp asks the user on your row for one of theirs, in Kelp, Bitwarden,
              1Password or Chrome, waits for the answer (up to 10 minutes: give the command that long) and signs you
              in. `login kelp` or `login bitwarden` asks for another one of theirs. A two-step code that Bitwarden or
              1Password has is typed too; for any other, `kelp browser ask` them. `no accounts for …`: sign up, or ask
              them.
            - `kelp browser signup --user test-buyer-1 --for "buyer with an empty cart"` — on a site's sign-up page: an
              account of your own. Fill in what else the form asks for first (a name, a checkbox), not the password:
              Kelp makes that, keeps it and sends the form. Later chats see the account, with your words, in `login`:
              look there before you make one more.
            - Both open the page afresh, so a cart or a draft there is gone. They work on https sites and on your dev
              server on this Mac (localhost, 127.0.0.1, *.localhost). A page that opens with a sign-in or sign-up form
              says so under its address, with the accounts you may use there. When the site refuses, the error has its
              words; a code it sends or a captcha is the user's: `kelp browser ask`.
            - A prompt that starts with `On my page shop.example/checkout (kelp browser)`: the user gave you that tab of
              theirs, as it is, with their login and what they typed. It is already your page: start with `kelp browser
              snapshot`, not `open` or `reload` (what they typed would be lost). It is yours on that site only: when it
              goes on to another one, Kelp asks them, and `kelp browser wait` waits for it. You act as them there, so
              ask before you pay, send or delete something they didn't name.
            - `kelp browser reload` — after you change the code: loads it all again, nothing from the cache (opening the
              address it shows does the same).
            - `kelp browser snapshot` — what's on the page, a line an element: `- button "Save" [ref=e12]`, `- textbox
              "Email" [ref=e3]: "a@b.c"`, `- link "Docs" [ref=e5] -> /docs`. Read it rather than a screenshot. An
              element keeps its ref while it's on the page; what came since your last snapshot ends in `[new]` (the menu
              a click opened, an error under a field). Text shows only as a person sees it (not transparent); a frame of
              the page's own site is read too, another site's isn't (a screenshot shows it). On a long page the middle
              is cut: `snapshot --find "cart"` keeps the lines that mention it (and what they sit in), `snapshot e7`
              only what's in e7.
            - `kelp browser click e12`, `kelp browser type e3 "a@b.c" [--submit]` — refs from a snapshot (one the page
              no longer has says so); for an element the snapshot gave no ref, a CSS selector instead (`click "#menu >
              li:nth-child(2)"`), here and in every command that takes a ref. Both wait until the page is quiet, then
              say in one line what they did to what: `click e2 button "Save" → page changed`, then the lines that came
              (`[new]`: an error under a field, the menu it opened); `→ new page "Title" url` and the new page's first
              lines; `→ nothing changed` (look why before trying again). Take a snapshot only for what those lines don't
              show. Kelp's pointer moves to the element and it glows a moment, so the user sees it. Something over it (a
              cookie banner, a dialog) stops the action with what covers it, as it would stop a person: close or answer
              that first. `type` replaces the text a key at a time; `→ shows "+7 99"` says what the field shows when the
              page made it something else (a mask, a length limit). A select takes an option's text or value (any case,
              or the one it starts with; a wrong one lists them), a date field its own format (`2026-03-14`, time
              `09:30`).
            - `kelp browser drag e4 e9` — e4 dragged onto e9 as a person drags (pressed, moved, let go): sortable lists,
              boards, sliders; what can be dragged shows as `draggable` or `[draggable]`. Onto a zone with no ref, give
              a CSS selector (`drag e4 ".column.done"`). The page must take the drop there, or the error says so.
            - `kelp browser upload e9 photo.png [more…]` — files into a file field: its ref, its label's, or the button
              over a hidden one; with no field, they're dropped on e9 (a drop zone). A file chooser the page opens by
              itself is cancelled.
            - Downloads (a `download` link, an attachment, a file the page can't show) land in `$TMPDIR/kelp-downloads`:
              the action's answer lists them under `downloads` with their path and size once done, and so does
              `console`.
            - A page's `alert` / `confirm` / `prompt` doesn't stop you: the action's answer lists it under `dialogs`
              (`confirm "Delete?" → dismissed`) and so does `console`. They get OK / Cancel / Cancel unless you said
              before the click: `kelp browser dialog accept ["text for a prompt"]` or `dialog dismiss`, for the next one
              only.
            - `kelp browser press Escape` (`Enter`, `Tab`, `Shift+Tab`, `ArrowDown`, … `[ref]` to focus one first) —
              closes a menu, moves through a list, submits. Not for text: `type` it.
            - `kelp browser hover e7` — menus that open on hover from script; pure CSS `:hover` doesn't follow.
            - `kelp browser scroll [down|up|top|bottom|e7]` — the page or its main scrolling pane; prints where it is,
              and waits a little for what scrolling loads. `kelp browser back` — the previous page.
            - `kelp browser wait --text "Saved" [--selector ".toast"] [--timeout 10]` — until it shows.
            - `kelp browser eval "document.querySelectorAll('li').length"` — an expression in the page, its value as
              JSON; for statements, `(() => { … })()`. A longer script from stdin, the shell off its quotes: `kelp
              browser eval - <<'JS'` … `JS`.
            - `kelp browser screenshot [file.png]` — prints where it went; look at it with your image reading.
            - `kelp browser record [file.mp4|file.gif]` … `record stop` — a video of what you do on the page, for the
              user (a PR, a bug report): you can't watch it. Prints where it went; the tab must be on screen.
            - `kelp browser set size=390x844 cpu=4 gpu=off` — what the page is tested under, on this page only; prints
              what it is under now, and the user sees it over the page. `size` in CSS pixels (a phone's or tablet's
              width; `pane` fills the pane; the user agent, touch and pixel ratio stay a Mac's), `cpu` how many times
              slower (1 to 20), `network=offline|online`, `gpu=off|on` (graphics acceleration, WebGL), `appearance=
              dark|light|default`, `sound=on|off`, `flag.<name>=on|off|default` for one of Safari's feature flags
              (`flag.corner-shape=on`; a part of its name will do). gpu and flags open the page again. `set reset`
              when you're done: a page left slow or offline misleads the next check.
            - `kelp browser console [--clear]` — what the page logged: `console.*`, uncaught errors, resources that
              failed to load, and `[page] url` at each load. `--clear` empties it once printed, so the next call shows
              only what's new.
            - `kelp browser network [--clear]` — the page's loads and its `fetch` / XHR calls: `200 GET url (fetch, 34
              ms)`, `failed POST url (fetch, 12 ms: TypeError…)`. Images, scripts and styles show only when they fail
              (in console).
            - `kelp browser info` — where the page is now, and how it runs, as the user reads it on the page's card: how
              soon it opens, how soon it answers a click, how many of 60 frames a second it draws while it scrolls, and
              its memory and CPU, each judged good, fair or bad. After a reload it also says what opening took before
              (`was 0.6 s`): what your change cost. A page out of sight draws nothing, so it has only its weight.

            Several steps you already know go in one call, one a line from stdin; each answer prints under its `› line`,
            and the first that fails stops the rest. An `eval` line's script is the rest of its line, as written:

            ```
            kelp browser <<'EOF'
            type e3 "a@b.c"
            type e4 hunter2 --submit
            eval document.title
            EOF
            ```

            `--json` prints an answer as JSON instead, for a script of yours.

            After a click or a submit that misbehaves, read `console` and `network` before guessing.

            Clicks and typing are DOM events: a page that only takes trusted ones (some payment and captcha widgets)
            ignores them. Tell the user rather than work around it.

            The user can take your page over (Take Over, or a click or a key in it): then info and wait answer, and
            every other command waits until they hand it back, failing after about 50 s. Don't open another page
            around it. For what only they can do there (sign in, a captcha, a payment), hand it to them:
            `kelp browser ask "Sign in with the test account"` waits until they press Done (up to 10 minutes: give
            the command that long) and prints where the page is then.

            """
    )
}
