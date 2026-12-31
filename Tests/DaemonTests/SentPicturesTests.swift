import Agents
import Core
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Daemon

/// An agent that takes a pasted picture: it `says` that it reads one for `seconds`, and then whether anything was typed
/// in that time. `shows` is its mark for the picture, and `then` what it does after that. A line sent is printed as it
/// came, without the folders of its paths and the marks of a paste. It has a line over its field, as Hermes does, which
/// gets nothing before that is there.
private func takesPictures(
    says: String = "Pasting…", seconds: Double = 0.6, shows: String = "$name ", then: String = ""
) -> AgentManifest {
    let script = #"""
        stty raw -echo; exec perl -e '
          $| = 1; print "\e[?2004h──\r\nready\r\n"; my $in = "";
          while (sysread(STDIN, my $c, 1)) {
            $in .= $c;
            if ($in =~ m{\e\[200~(?:.*/)?([^/]*\.(?:png|jpeg))\e\[201~$}s) {
              my $name = $1; $in = ""; print "SAYS"; select(undef, undef, undef, SECONDS);
              my $r = ""; vec($r, 0, 1) = 1;
              print "\r\e[K", (select($r, undef, undef, 0) ? "early" : "in time"), " $name\r\nSHOWS"; THEN;
            } elsif ($c eq "\r") {
              $in =~ s/\r$|\e\[20[01]~//g; $in =~ s{/(?:\\.|[^\\\s])*/}{}g; print "\r\e[Ksent [$in]\r\n"; $in = "";
            }
          }'
        """#
    let words = ["SAYS": says, "SECONDS": "\(seconds)", "SHOWS": shows, "THEN": then]
    let run = words.reduce(script) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
    return AgentManifest(id: "looks", name: "Looks", command: "/bin/bash", args: ["-c", run])
}

/// A chat with one that takes pictures, and those `named` in its folder.
private struct Looks {
    let w: (d: Daemon, c: RPCClient, root: URL), id: String, message: String

    init(_ agent: AgentManifest, takes: String?, _ named: [String] = ["a.png", "b c.png"]) async throws {
        var agent = agent
        agent.pictures = takes.flatMap(AgentManifest.Pictures.init)
        let w = try daemon(agents: [agent])
        let paths = named.map { w.root.appendingPathComponent($0) }
        for path in paths { try writePicture(to: path, .png) }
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
/// known to take one gets the path as words. A path is no command, so a space goes before one, and one goes after a
/// name (`AgentManifest.spaced`).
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
        ("Look at @README.md", "sent [Look at @README.md ]"), (alone, takes == "named" ? "sent []" : "sent [ a.png ]")
    ] {
        try await chat.send(text)
        #expect(try await waitFor(10) { try await chat.lines().last == line })
    }
}

/// The first message to Agents Overview starts its agent, which gets the picture as one of any later message.
@Test func theMessageThatStartsOverviewGivesItsPicture() async throws {
    var agent = takesPictures()
    agent.pictures = .named
    let w = try daemon(agents: [agent])
    defer { w.d.stop() }
    _ = try w.d.settings.set(SettingKeys.overviewTalk.key, .string("everywhere"))
    _ = try w.d.settings.set(SettingKeys.overviewAgent.key, .string(agent.id))
    let file = w.root.appendingPathComponent("sea.png")
    try writePicture(to: file, .png)
    let chat = try await w.c.call(OverviewSend(text: "\(ShellQuote.escapedPath(file.path)) Make it like this"))
    #expect(
        try await waitFor(20) {
            let shown = try await w.c.call(SessionRead(id: chat.id, screen: true))
            return shown.contains("in time sea.png") && shown.contains("sent [ Make it like this]")
        })
}

/// A photo of a kind agents can't read goes as a copy they can, and the words name the photo itself. One that is no
/// picture inside is only named. fx opens each picture named that it can, so one it has as a copy isn't. Muse opens the
/// first, unless an "@" is before it.
@Test(arguments: [
    ("looks", "web.png photo.heic broken.png Look"), ("fx", "photo.heic broken.png Look"),
    ("muse", "@web.png photo.heic broken.png Look")
])
func aPhotoGoesAsACopyTheAgentReads(id: String, words: String) async throws {
    var agent = takesPictures()
    agent.id = id
    let chat = try await Looks(agent, takes: "named")
    defer { chat.w.d.stop() }
    let files = ["web.png", "photo.heic", "broken.png"].map { chat.w.root.appendingPathComponent($0) }
    try writePicture(to: files[0], .jpeg)
    try writePicture(to: files[1], .heic)
    try Data("no picture".utf8).write(to: files[2])
    try await chat.send(files.map(\.path).joined(separator: " ") + " Look")
    #expect(try await waitFor(20) { try await chat.lines().last == "sent [ \(words)]" })
    #expect(try await chat.lines().filter { $0.hasPrefix("in time") } == ["in time web.jpeg", "in time photo.jpeg"])
}

/// One that takes only so many of a message gets the first as pictures, and the path of each: its model opens the
/// others itself, and the chat shows them all.
@Test(arguments: [("omp", "bare", 5), ("hermes", "named", 1)])
func picturesPastTheNumberGoByTheirPaths(id: String, takes: String, count: Int) async throws {
    var agent = takesPictures(seconds: 0.05)
    agent.id = id
    let names = (1...7).map { "\($0).png" }, chat = try await Looks(agent, takes: takes, names)
    defer { chat.w.d.stop() }
    try await chat.send(chat.message)
    let shown = names.prefix(count).map { "in time " + $0 } + ["sent [ \(names.joined(separator: " ")) Look at both]"]
    #expect(try await waitFor(20) { try await chat.lines().suffix(shown.count) == shown })
}

/// An agent is given the picture itself, or one it takes: of a kind it reads, within its weight and size, by a plain
/// name. A copy stands as the photo does and is never larger, and one that can be seen through stays so.
@Test(arguments: [
    ("claude", "a#b.gif", UTType.gif, [8, 6], "itself"), ("crush", "a.gif", .gif, [8, 6], "a.jpeg 6×8"),
    ("claude", "a.heic", .heic, [6, 4], "a.jpeg 4×6"), ("claude", "clear.tiff", .tiff, [6, 4], "clear.png 6×4"),
    ("claude", "long.png", .png, [8200, 410], "long.jpeg 205×4096"),
    ("claude", "clear.png", .png, [1600, 1600], "itself"),
    ("crush", "clear.png", .png, [1600, 1600], "clear.png 800×800"), ("omp", "a#b.png", .png, [8, 6], "a-b.png"),
    ("qwen", "a\u{A0}b.JPG", .jpeg, [8, 6], "a-b.jpeg"), ("omp", "a b é.JPG", .jpeg, [8, 6], "itself"),
    ("claude", "a.png", .jpeg, [8, 6], "a.jpeg"), ("claude", "a.jpg", .heic, [6, 4], "a.jpeg 4×6"),
    ("muse", "long.png", .png, [6200, 310], "long.jpeg 205×4096"),
    ("fx", "clear.png", .png, [1600, 1600], "clear.png 800×800"), ("hermes", "a#b.png", .png, [8, 6], "a-b.png")
])
func anAgentIsGivenAPictureItTakes(agent: String, name: String, type: UTType, size: [Int], given: String) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    let file = folder.appendingPathComponent(name)
    try writePicture(to: file, type, size, isClear: name.hasPrefix("clear"))
    let limits = PictureLimits.of(agent), fit = URL(fileURLWithPath: try #require(PictureCopy.fit(file.path, limits)))
    defer { for url in [folder, fit.deletingLastPathComponent()] { try? FileManager.default.removeItem(at: url) } }
    let data = try Data(contentsOf: fit), source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    let picture = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let isSame = try data == Data(contentsOf: file)
    let copy = "\(fit.lastPathComponent) \(picture.width)×\(picture.height)"
    let shown = fit.path == file.path ? "itself" : isSame ? fit.lastPathComponent : copy
    #expect(shown == given && data.count <= limits.bytes)
}

/// A picture turned on its side as a phone's photo is, or one that can be seen through. A large one of these is noise,
/// which weighs all its bytes.
func writePicture(to url: URL, _ type: UTType, _ size: [Int] = [6, 4], isClear: Bool = false) throws {
    let alpha: CGImageAlphaInfo = isClear ? .premultipliedLast : .noneSkipLast
    let drawn = try #require(
        CGContext(
            data: nil, width: size[0], height: size[1], bitsPerComponent: 8, bytesPerRow: 4 * size[0],
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: alpha.rawValue))
    if isClear, let bytes = drawn.data { arc4random_buf(bytes, 4 * size[0] * size[1]) }
    let file = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
    let turned = isClear ? [:] : [kCGImagePropertyOrientation: 6]
    CGImageDestinationAddImage(file, try #require(drawn.makeImage()), turned as CFDictionary)
    #expect(CGImageDestinationFinalize(file))
}

/// The next picture goes in as the one before has its mark, not after two seconds, also where that isn't before the
/// cursor: Qwen Code has it over its field, and Copilot's cursor may stay at the start of the field. The end of a row
/// breaks Copilot's mark in two.
@Test(arguments: [
    ("looks", "$name "), ("qwen", #"$name\r\n\n\n\n──\r\n> "#), ("copilot", #"[image: $name]\r"#),
    ("copilot", #"[image:\r\n$name]\r"#)
])
func theNextPictureComesWithTheMark(id: String, mark: String) async throws {
    var agent = takesPictures(says: "", seconds: 0.05, shows: mark)
    agent.id = id
    let chat = try await Looks(agent, takes: "named", (1...5).map { "\($0).png" }), start = ContinuousClock.now
    defer { chat.w.d.stop() }
    _ = try await chat.w.c.call(SessionReport(id: chat.id, state: "idle"))   // else what it prints is taken for work
    #expect(try await waitFor { chat.w.d.sessions.existing(chat.id)?.snapshot.status == .idle })
    try await chat.send(chat.message)
    #expect(try await waitFor(20) { try await chat.lines().last == "sent [ Look at both]" })
    #expect(start.duration(to: .now) < .seconds(8))
}

/// What an agent prints by itself doesn't say that it has the picture: a face that blinks over its field, or the
/// seconds Qwen Code counts there at work. Its mark does, and one that shows none has two seconds to take the picture.
@Test(arguments: [("looks", "$name ", 0.6), ("looks", "", 1.5), ("qwen", "", 1.5)])
func anAgentThatPrintsGetsAPictureBeforeTheWords(id: String, mark: String, seconds: Double) async throws {
    let face = #"\e7\e[1;1H*\e8"#
    var agent = takesPictures(says: face, seconds: seconds, shows: mark)
    agent.id = id
    let chat = try await Looks(agent, takes: "named")
    defer { chat.w.d.stop() }
    if id == "qwen" {
        _ = try await chat.w.c.call(SessionReport(id: chat.id, state: "working"))
        #expect(try await waitFor { chat.w.d.sessions.existing(chat.id)?.snapshot.status == .working })
    }
    try await chat.send(chat.message)
    let shown = ["in time a.png", #"in time b\ c.png"#, "sent [ Look at both]"]
    #expect(try await waitFor(20) { try await chat.lines().suffix(3) == shown })
}

/// Words are keys in a dialog, so when one opens while the agent reads a picture, they wait until it is over. The
/// pictures' paths are then words.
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
    // Over the chat's field, once the question is told.
    func waits() -> Int { live.state.withLock { $0.pendingPrompts.count + ($0.record.next?.count ?? 0) } }
    #expect(try await waitFor(10) { waits() == 1 })
    #expect(
        live.state.withLock { $0.owed.count + ($0.record.next?.count ?? 0) } == 1, "a pause now keeps the words once")
    _ = try await chat.w.c.call(SessionWrite(id: chat.id, text: "\r"))
    _ = try await waitFor(20) { try await chat.lines().last?.contains("sent") == true }
    let lines = try await chat.lines()
    #expect(lines == ["answered []", #"sent [ a.png b\ c.png Look at both]"#])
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
    let own =
        "/var/T/kelp-0A1B2C3D.png /tmp/kelp-501/paste/x.png /T/kelp-chat-5e/1-1/Picture.png /T/kelp-0A1B2C3D.tiff "
        + "/T/kelp-0A1B2C3D/IMG_1.HEIC /p/kelp-look.png /p/IMG_2.HEIC Look"
    var sent = SentPictures("Look")
    sent.files = own.split(separator: " ").dropLast().map(String.init)
    #expect(LiveSession.words(of: sent, for: .bare) == "/p/kelp-look.png /p/IMG_2.HEIC Look")
    let copied = Set(sent.files.filter(SentPictures.needsCopy))
    #expect(
        LiveSession.words(of: sent, for: .named, copied: copied) == "/p/IMG_2.HEIC Look",
        "no agent knows it from its copy")
    #expect(LiveSession.words(of: sent, for: .unread) == own, "its chat has only the path to show it by")
    #expect(LiveSession.words(of: sent, for: .bare, given: 5) == own, "the chat shows them all by their paths")
}
