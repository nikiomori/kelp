# Kelp on your phone

Settings › Phone puts your agents in a phone's browser: the list, what each said, Allow and Deny, a reply, Stop, and
a notification when one needs you. It's a web page, not an app from a store, and Kelp serves it itself.

The chats that need you are together at the top, the one that has waited longest first, each a card with its question and
its answers. Under them it looks like Kelp's sidebar: each project with its other chats, a chat's state in its name (red
when it failed, bold when it finished and you haven't looked), its plan's progress or why its requests to the model
fail, and the chats of no project under Chats. The plans' limits are one line at the foot, those the sidebar's foot
shows by its settings; a tap opens their names and windows. Under a project's chats are the list panels of your
extensions: a tap runs the panel's command on the Mac and shows its rows.

A chat reads as the Mac's Chat does: your messages on a block, the agent's words, and a grey line for what it did in
between. A tap on that line opens its steps: the files it read and edited and the commands it ran, without what they
printed. The newest 64 KB of steps are sent. While the agent works, the last line is what it runs now, or why a request
to the model failed and when it is sent again, and one line over the field is its plan. A question or a permission is
asked in the field itself. Stop stands in Send's place while the agent works and you have typed nothing.

An agent's words show while it writes them, as on the Mac. At the end of the chat the page follows them; scrolled up, it
stays where you read until you send something. The page asks for them only while you look at the chat, three times a
second at most, and gets only what is new; put the phone away and it stops asking. The words of Antigravity, Cursor,
Droid and an OpenBot bot come once they are in the agent's file, and a shared chat's page shows finished messages alone.

## How a phone gets to your Mac

kelpd serves the page and answers its calls on a port of localhost (47611, `phone.port` in settings.json). Nothing
outside the Mac reaches that port by itself; one of these brings the phone there:

- **Tailscale.** Kelp has Tailscale serve the port at your Mac's name in your tailnet
  (`https://<mac>.<tailnet>.ts.net:8443`). Your tailnet's access rules must allow the phone to reach the Mac on port 8443.
  Settings walks through it a step at a time: Tailscale on this Mac, signed in, HTTPS turned on for the tailnet (its
  button opens Tailscale's page for that), Tailscale on the phone, then the pairing code. Each step ticks itself once
  Tailscale reports it done, and a problem shows on its own step. With a phone paired the steps fold into one Ready line.
- **Your own address.** A tunnel or a proxy of yours (Tailscale Funnel, Cloudflare Tunnel, nginx) that shows the port
  at an HTTPS address; you give Kelp that address. It has to stay the same: a phone keeps its pairing for the address
  it paired at.
- **A relay.** A server with a public address the Mac keeps a connection open to (`relay/`). Kelp's own runs at
  `phone.kelpide.com`; you can run yours. The relay serves the page, so choose one you trust (below).

Kelp records the private Tailscale routes it creates. On restart it checks for a leftover route even if Phone is off
or the local port is occupied. If you already published the same address yourself, Kelp can use it while Phone is on.
That route stays under your control when you switch Phone off. This also applies to matching routes inherited from a
Kelp version that did not record ownership.

Push doesn't take any of these roads: the Mac sends it to the phone's browser's push service (Apple's, Google's,
Mozilla's, Microsoft's), encrypted for that browser (RFC 8291) and signed as the Mac's (VAPID).

## Pairing

Settings › Phone › Show Pairing Code gives a link with a QR code: `<address>/#pair=<mac id>.<key>`. The key is 32
random bytes, good for one phone and ten minutes, and sits in the fragment, which a browser never sends anywhere.
The browser saves its own device key before sending the pairing request. The Mac confirms the pairing once it has
saved that key and the device record. If the connection drops after the Mac accepts it, the browser can recover on
reconnect with the saved device key. A new pairing always requires a browser page that supports device keys.

Settings › Phone lists the phones paired; Remove forgets one, and its key stops opening anything.

## What's sealed

Every call is `POST /api/call {mac, device, box}`. `box` is base64url of AES-256-GCM's nonce (12 bytes),
ciphertext and tag (16), JSON inside, with what it is as additional data: `q` a request, `r<n>` its answer,
`e<n>.<i>` the i-th event of the stream request `n` opened. So nothing can be swapped between directions or streams.

`n` is the phone's clock in 1/4096 ms and never repeats. The Mac refuses one it saw, one more than five minutes behind
the newest, and after a restart anything that could have been seen (the newest it wrote down and a second over it).

Refusals go unsealed: 401 a phone that isn't paired or a box that doesn't open, 409 a number seen before.

The code: `Sources/Daemon/Phone/` (the Mac), `Sources/Daemon/Resources/phone/js/seal.js` and `api.js` (the phone).

## What a paired phone may do

Read the agents and their conversations, mark one read, answer Allow or Deny to the question the phone was shown
(the Mac checks its ID even when the next question has identical text), or This Session where the agent offers it,
answer several chats asking the same at once (Allow All gives each chat its own answer, checked the same way), read
the plans' limits, pick one of a question's answers where it
lists them (by its label, while that question is still asked), answer a dialog of several questions all at once, type a
reply, send photos with it (the Mac saves them and names them in the message, as its own chat does; agents on this Mac
only), or press Esc to stop one. ⋯ in a chat renames it, marks it unread, or closes it for good, which asks first.
A reply to a working agent waits on the Mac until its turn ends, as in Kelp's own chat; the phone can send it at once or
take it back. A slash command goes in at once, and so does a reply to an agent whose conversation Kelp can't read.
Once files changed, a line over the field says how many, and a tap opens them: everything that differs from where the
chat's branch left its base, committed or not (in a folder of several repositories, only what isn't committed). A file
of more than 100 KB of changes is named without its lines. At the foot is the branch's pull request with its checks.
Merge… asks first and offers GitHub's three ways; it goes through only while the commit the phone showed is still the
latest, and only for the pull request of that chat's branch. A pull request on GitLab or Bitbucket is shown but merged
on the Mac or where it is hosted.
Starting a new agent is off until Settings › Phone turns it on. The phone can then start the agents found on this Mac
in the projects Kelp lists: New Chat at the foot of the list asks for the project, the one this phone started in last to
begin with, the agent and what to do. Projects with a custom sidebar color use it on the phone in both light and dark mode.

It can open an extension's list panels and run the actions of their rows that are a command (`run`). It asks each time
and shows the command first, also where the Mac doesn't ask; the Mac runs it only if the panel still makes that command
of that row. Only extensions that are on and allowed in Settings › Extensions are there. Panels that are web pages stay
on the Mac, since a page can run any command, and so do actions that open a terminal, a file or an agent, and a panel's
toolbar. A panel runs in the project's first workspace, whether Kelp's window is open or not. It refreshes only while
you look at it, every five seconds at most; its command has 15 seconds to answer.

It can read the tabs of Kelp's browser, by name and address, and open a link there, which comes as a tab behind the one
in front. A tapped tab opens in the phone's own browser. Private tabs and locked spaces stay on the Mac, and so do pages
of a server on the Mac and addresses with a password in them. While the Browser extension is off, the phone has no tabs.

The phone can show turns from Claude Code, Codex, pi and oh-my-pi (OMP), including agents in SSH projects. For any
other agent it shows the terminal's screen as text, read every two seconds while you look, with esc, tab, ↑, ↓ and
return over the field. Show Terminal in ⋯ does the same for any chat, for a menu its conversation doesn't show.
For OMP it reads the conversation the process has open, not the most recently changed chat in the same folder.

Where the Mac has a language beside English, Translate to … in ⋯ shows what an agent says in it. It is the switch of the
Mac's own chat: turned on in one place, it is on in the other. The Mac translates (macOS 26.4 or later), so no text goes
to a translation service, and only Kelp's window can have macOS do it: with Kelp closed the phone shows what it had
translated already and the original of the rest, and says why. Words that are being written show as they are, and in
your language once their paragraph is whole. What an agent did is told in the phone's language either way, English or
Russian.

While Settings › Agents has "Talk to Agents Overview" On Phone or Everywhere, the line under the list writes to Agents
Overview, the agent for every project, and shows its conversation with the chats it names as rows to tap. It is the same
chat as on the Mac. Asked to, it starts agents, at most three for one message, even where Settings › Phone keeps starting
agents off: talking to it is a permission of its own. A phone can't change that setting, and what Overview may do is
held by the Mac.
With that setting on, coming back to the page after 30 minutes or more shows once which chats finished meanwhile, each
with its recap or last words. The phone works this out by itself from the time it last showed the list.

⋯ over the list says what the phone is told of: an agent that asks or fails, and, off until you turn it on, one that
finished while you were away from the Mac. A muted chat stays quiet. The `phone.url` channel gets only the first kind.

A phone acts as you: what it does goes through the same calls Kelp's window makes.

## Sharing a chat

Share… in a chat's menu makes a link that anyone can open in a browser, without Kelp: `<address>/chat.html#<mac
id>.<link id>.<key>`. It needs an address others reach, so Kelp's relay or your own; with Tailscale only people in your
tailnet can open it. The Mac has to be awake.

- **What it shows.** The chat's name, your prompts and the agent's answers, and new ones within seconds. Commands, their
  output and files are left out; an answer can still quote one. Claude Code, Codex, pi and oh-my-pi only.
- **What it can't do.** A call sealed with a link's key gets this one read. Every other call, a phone's included, is
  refused, so a link opens no other chat, project or limit, and answers nothing.
- **When it ends.** After the hour, day or week you chose, with Stop Sharing, when the chat closes or restarts, or when
  the way phones connect changes. The Mac checks at every call. While the link works the chat's row carries a mark.
- **Who can read it.** Whoever has the link: it carries the key. A relay sees that link's random id and how much
  passes. Many people can read at once; the Mac reads the conversation at most every 3 seconds for all of them.

## What each party sees

| | sees | doesn't see |
| --- | --- | --- |
| Tailscale, your tunnel | that a phone talks to your Mac, how much | anything said: it's sealed |
| A relay | which Mac and which phone (random ids), how much | anything said |
| The push service | that a notification went to this browser | its words: encrypted for the browser |
| Kelp's authors | nothing, unless you choose Kelp's relay; then what a relay sees | |

## What it doesn't guard against

- **A server that serves the page.** The page runs the code that holds the key. A relay that served another page
  could take the key from a pairing link. With Tailscale or your own address, kelpd serves the page from inside Kelp,
  and only what passes is on the way.
- **A phone that's unlocked in someone else's hands.** The pairing lives in the browser's storage on the phone.
  Remove the phone in Settings › Phone.
- **This Mac.** Whoever runs code on it can read the keys from your keychain.

## Check it yourself

- Run `node --test Tests/Phone/markdown.test.mjs` to check how the phone displays an agent's Markdown.
  `Tests/Phone/api.test.mjs` checks how it reads an agent's question, `Tests/Phone/russian.test.mjs` that the page has
  Russian for what Kelp itself says in English (`js/russian.js`), and `Tests/Phone/words.test.mjs` that no word of
  the page is listed twice.
- From the repository root, run `python3 -m http.server --bind 127.0.0.1` and open
  `http://127.0.0.1:8000/Tests/Phone/conversation.html` to check live updates, scrolling, a question's answers and Copy
  with a sample chat, and `Tests/Phone/list.html` for This Session, Allow All, plans, Chats and the limits.
  `Tests/Phone/overview.html` checks the line to Agents Overview, its conversation and what finished while
  you were away. `Tests/Phone/sending.html` checks a dialog of several questions, the replies that wait for the turn's
  end, and where the page goes with what you send. `Tests/Phone/menu.html` checks a chat's menu, its terminal and keys,
  and what the phone is told of.
  `Tests/Phone/needs.html` checks the chats that need you, New Chat and the limits' line. `Tests/Phone/shared.html` checks the page of a shared chat,
  `Tests/Phone/panel.html` an extension's panels, `Tests/Phone/chat.html` a run's steps, the plan's line and Stop,
  `Tests/Phone/live.html` an agent's words while it writes them.
- `swift test --filter 'aPhone|aSubscription|thePhones|aBusyPhonePort|phoneStateChanges|onlyKelps|boxesNodeSealedOpen|aPushIs|noNumberCountsTwice|aSharedLink'`: boxes sealed by
  another implementation opened here, the replay rules, RFC 8291's Appendix A as the push vector, a phone pairing and
  allowing end to end, This Session, the limits.
- Serve the repository on localhost and open `Tests/Phone/access.html` in a fresh browser profile to check interrupted pairing, live updates and push subscription recovery.
- `curl http://127.0.0.1:47611/` with Settings › Phone on: the page, as the phone gets it.
- `relay/README.md`: running a relay of your own.
