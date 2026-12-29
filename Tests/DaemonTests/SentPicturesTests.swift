import Agents
import Core
import Foundation
import Testing

@testable import Daemon

/// An agent that takes a pasted picture: it `says` that it reads one for `seconds`, and then whether anything was typed
/// in that time. A line sent is printed as it came, without the folders of its paths. `first` and `then` are what it
/// does before and after it reads one, and `shows` comes on the screen together with the picture.
private func takesPictures(
    says: String = "Pasting…", seconds: Double = 0.6, first: String = "", shows: String = "", then: String = ""
) -> AgentManifest {
    let script = #"""
        stty raw -echo; exec perl -e '
          $| = 1; print "\e[?2004hready\r\n"; my $in = "";
          while (sysread(STDIN, my $c, 1)) {
            $in .= $c;
            if ($in =~ m{\e\[200~(?:.*/)?(.*?)\e\[201~$}s) {
              my $name = $1; $in = ""; FIRST; print "SAYS"; select(undef, undef, undef, SECONDS);
              my $r = ""; vec($r, 0, 1) = 1;
              print "\r\e[K", (select($r, undef, undef, 0) ? "early" : "in time"), " $name\r\nSHOWS"; THEN;
            } elsif ($c eq "\r") {
              $in =~ s/\r$//; $in =~ s{/(?:\\.|[^\\\s])*/}{}g; print "sent [$in]\r\n"; $in = "";
            }
          }'
        """#
    let words = ["SAYS": says, "SECONDS": "\(seconds)", "FIRST": first, "SHOWS": shows, "THEN": then]
    let run = words.reduce(script) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
    return AgentManifest(id: "looks", name: "Looks", command: "/bin/bash", args: ["-c", run])
}

/// A chat with one that takes pictures, and two of them in its folder.
private struct Looks {
    let w: (d: Daemon, c: RPCClient, root: URL), id: String, message: String

    init(_ agent: AgentManifest, takes: String?) async throws {
        var agent = agent
        agent.pictures = takes.flatMap(AgentManifest.Pictures.init)
        let w = try daemon(agents: [agent])
        let paths = ["a.png", "b c.png"].map { w.root.appendingPathComponent($0) }
        for path in paths { try Data().write(to: path) }
        let id = try await w.c.call(SessionCreate(cwd: w.root.path, agent: agent.id)).id
        #expect(try await waitFor(10) { w.d.sessions.existing(id)?.takesPastes == true })
        message = paths.map { ShellQuote.escapedPath($0.path) }.joined(separator: " ") + " Look at both"
        (self.w, self.id) = ((w.d, w.c, w.root), id)
    }

    func send(_ text: String) async throws { _ = try await w.c.call(SessionSend(id: id, text: text)) }
    func lines() async throws -> [String] {
        try await w.c.call(SessionRead(id: id, screen: true)).split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
    }
}

/// A picture a message begins with goes in a paste of its own, and the words once the agent has it. An agent that isn't
/// known to take one gets the path as words. A path is no command, so a space goes before one.
@Test(
    arguments: [
        ("named", "Pasting…", ["in time a.png", #"in time b\ c.png"#, "sent [ Look at both]"]),
        ("bare", "Loading…", ["in time a.png", #"in time b\ c.png"#, #"sent [ a.png b\ c.png Look at both]"#]),
        (nil, "", [#"sent [ a.png b\ c.png Look at both]"#])
    ] as [(String?, String, [String])])
func anAgentGetsAPictureAsATerminalGivesIt(takes: String?, says: String, shown: [String]) async throws {
    let chat = try await Looks(takesPictures(says: says), takes: takes)
    defer { chat.w.d.stop() }
    try await chat.send(chat.message)
    #expect(try await waitFor(20) { try await chat.lines().suffix(shown.count) == shown })
    #expect(chat.w.d.sessions.existing(chat.id)?.snapshot.title == "Look at both")
    let alone = String(chat.message.prefix { $0 != " " })
    for (text, line) in [
        ("/etc/hosts is long", "sent [ hosts is long]"), ("/compact now", "sent [/compact now]"),
        (alone, takes == "named" ? "sent []" : "sent [ a.png]")
    ] {
        try await chat.send(text)
        #expect(try await waitFor(10) { try await chat.lines().last == line })
    }
}

/// What an agent at work prints doesn't say that it has the picture.
@Test func anAgentAtWorkGetsAPictureBeforeTheWords() async throws {
    let spins = "for (1 .. 3) { print q(.); select(undef, undef, undef, 0.1) }"
    let chat = try await Looks(takesPictures(seconds: 1.2, first: spins), takes: "named")
    defer { chat.w.d.stop() }
    _ = try await chat.w.c.call(SessionReport(id: chat.id, state: "working"))
    #expect(try await waitFor { chat.w.d.sessions.existing(chat.id)?.snapshot.status == .working })
    try await chat.send(chat.message)
    let shown = ["in time a.png", #"in time b\ c.png"#, "sent [ Look at both]"]
    #expect(try await waitFor(20) { try await chat.lines().suffix(3) == shown })
}

/// Words are keys in a dialog, so when one opens while the agent reads a picture, they wait until it is over. The next
/// picture's path is then a word.
@Test func wordsWaitForADialogThatOpensOverAPicture() async throws {
    let asks = #"""
        my ($keys, $k) = ("", "");
        while (sysread(STDIN, $k, 1) && $k ne "\r") { $keys .= $k }
        print "\e[2J\e[Hanswered [$keys]\r\n❯ "
        """#
    let menu = #"\r\n› 1. Yes, proceed (y)\r\n  2. No (esc)"#
    var agent = takesPictures(shows: menu, then: asks)
    agent.id = "crush"   // one whose conversation Kelp reads, so what it was told is kept
    let chat = try await Looks(agent, takes: "named")
    defer { chat.w.d.stop() }
    try await chat.send(chat.message)
    let live = try #require(chat.w.d.sessions.existing(chat.id))
    try #require(try await waitFor(20) { try await chat.lines().contains("› 1. Yes, proceed (y)") })
    #expect(try await waitFor(10) { live.state.withLock { !$0.pendingPrompts.isEmpty } })
    #expect(live.state.withLock { $0.owed.count } == 1, "a pause now keeps the words once")
    _ = try await chat.w.c.call(SessionWrite(id: chat.id, text: "\r"))
    _ = try await waitFor(20) { try await chat.lines().last?.contains("sent") == true }
    let lines = try await chat.lines()
    #expect(lines == ["answered []", #"❯ sent [ b\ c.png Look at both]"#])
}

/// A chat is named after the words of its first message.
@Test func aPicturesPathNamesNoChat() async throws {
    let chat = try await Looks(takesPictures(), takes: "named")
    defer { chat.w.d.stop() }
    chat.w.d.sessions.autoTitle(session: chat.id, prompt: chat.message)
    #expect(chat.w.d.sessions.existing(chat.id)?.snapshot.title == "Look at both")
}

/// What Kelp saved is nothing to work on: only the user's own file is named beside its picture.
@Test func aPictureOfKelpsOwnIsntNamed() {
    let own = "/var/T/kelp-0A1B2C3D.png /tmp/kelp-501/paste/x.png /T/kelp-chat-5e/1-1/Picture.png /p/kelp-look.png Look"
    var sent = SentPictures("Look")
    sent.files = own.split(separator: " ").dropLast().map(String.init)
    #expect(LiveSession.words(of: sent, for: .bare) == "/p/kelp-look.png Look")
    #expect(LiveSession.words(of: sent, for: .named) == "Look")
    #expect(LiveSession.words(of: sent, for: .unread) == own, "its chat has only the path to show it by")
}
