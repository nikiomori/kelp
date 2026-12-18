import AppKit
import GhosttyKit
import TestSupport
import Testing

@testable import TerminalKit

/// Tests that start a terminal take turns: two logins started at once can fail, and Ghostty then prints "failed to launch
/// the requested command" over what the program shows (it did on CI).
@MainActor var terminalTaken = false
@MainActor func takeTerminal() async throws {
    #expect(try await waitFor(120) { !terminalTaken })
    terminalTaken = true
}

/// A terminal closed while programs set titles (an agent's replayed history has thousands): each is a message in the app's
/// mailbox, which only a tick on the main thread empties, so freeing the surface there waited for itself. The app stopped
/// for good, so a hang here ends the run instead of holding it up.
@Test @MainActor func closingATerminalLeavesTheAppRunning() async throws {
    try await takeTerminal()
    defer { terminalTaken = false }
    let finished = DispatchSemaphore(value: 0)
    defer { finished.signal() }
    Thread.detachNewThread {
        if finished.wait(timeout: .now() + 45 * testSlowness) == .timedOut {
            fatalError("closing a terminal held the main thread")
        }
    }
    let script = tmp().appendingPathComponent("kelp-titles-\(UUID().uuidString).sh")
    try #"while :; do printf '\033]0;a title\007'; done"#.write(to: script, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: script) }
    var closing: GhosttyTerminalView? = GhosttyTerminalView(
        command: "/bin/sh " + script.path, cwd: tmp().path)
    let stays = GhosttyTerminalView(command: "/bin/sh " + script.path, cwd: tmp().path)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = NSView(frame: w.contentLayoutRect)
    try w.contentView?.addSubview(#require(closing))
    w.contentView?.addSubview(stays)
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    var titles = 0
    closing?.onTitle = { _ in titles += 1 }
    stays.onTitle = { _ in titles += 1 }
    #expect(try await waitFor(15) { titles >= 500 })
    autoreleasepool {   // gone now, not when the run loop next turns: the wait below is for its surface
        closing?.removeFromSuperview()
        closing = nil
    }
    // A program that went on printing would never let it go.
    #expect(try await waitFor(15) { GhosttyRuntime.shared.retiring == 0 })
    let before = titles
    #expect(try await waitFor(5) { titles > before })   // the one left goes on
}

@Test func copyLeavesTheTUIBehind() {
    // An agent's gutter and padding to the right edge.
    #expect(TerminalCopy.clean("  func a() {   \n      return 1\n  }  ") == "func a() {\n    return 1\n}")
    // A box: its sides go, the text stays.
    #expect(TerminalCopy.clean("│ npm test   │\n│ 3 passed   │") == "npm test\n3 passed")
    // Plain text is untouched.
    #expect(TerminalCopy.clean("a b\nc") == "a b\nc")
}

/// A Markdown quote as Claude Code draws it, bar and all: the text alone is what's copied.
@Test func copyLeavesAQuotesBarBehind() {
    let rows = "  ▎ trained a small model\n  ▎\n  ▎ ask it for a reply\n  ▎\n  ▎ it's my first real tune"
    let text = "trained a small model\n\nask it for a reply\n\nit's my first real tune"
    #expect(TerminalCopy.clean(rows) == text)   // from the row's start
    #expect(TerminalCopy.clean(String(rows.dropFirst(2)), from: 2) == text)   // from the bar
    #expect(TerminalCopy.clean(String(rows.dropFirst(4)), from: 4) == text)   // from the text: no bar on the first row
    #expect(TerminalCopy.clean("  ▎ one two\n  ▎ three", columns: 12) == "one two three")   // wrapped at the edge
    // Around other text it stays apart from it, by its indent.
    #expect(TerminalCopy.clean("Here:\n\n  ▎ a quote\n\n  Next", from: 2) == "Here:\n\n  a quote\n\nNext")
    #expect(TerminalCopy.clean("▎▎▎ 30%\n▎ next") == "▎▎▎ 30%\n  next")   // a progress bar isn't one
}

/// A whole reply selected from Claude Code's dot: the dot and gutter go, wrapped rows join, the quote keeps its indent.
@Test func copyLeavesTheAgentsDotBehind() {
    let rows = [
        "● Final text:", "", "  ▎ i deleted 180k tokens", "  ▎", "  ▎ kept the ones that show up in",
        "  ▎ real text", "", "  What changed:", "  - Added «then had the bigger", "    gemma teach it»."
    ].joined(separator: "\n")
    let text =
        "Final text:\n\n  i deleted 180k tokens\n\n  kept the ones that show up in real text\n\n"
        + "What changed:\n- Added «then had the bigger gemma teach it»."
    #expect(TerminalCopy.clean(rows, columns: 34) == text)
    #expect(TerminalCopy.clean("• done") == "done")
    #expect(TerminalCopy.clean("• a\n• b") == "• a\n• b")   // a list, not a reply
}

/// A command Claude Code wrapped in its gutter (wrap-ansi, `hard`, `trim: false`, 30 columns in a 32-column terminal),
/// copied from its first character: one line again.
let wrappedCommand =
    "! cd /Users/username/projects/Kelp && swift build -c release --product kelp && swift test --parallel --quiet"
    + #" && (git cat-file -e 4b825dc642cb6eb9a060e54bf8d69288fbee4904 2>/dev/null && echo "дерево есть" || echo "пустого дерева нет")"#
let wrappedRows = [
    "! cd ", "/Users/username/projects/Kelp ", "&& swift build -c release ", "--product kelp && swift test ",
    "--parallel --quiet && (git ", "cat-file -e 4b825dc642cb6eb9a0", "60e54bf8d69288fbee4904 ",
    #"2>/dev/null && echo "дерево "#, #"есть" || echo "пустого дерева "#, #"нет")"#
]

@Test func copyJoinsRowsAProgramWrapped() {
    let copied = wrappedRows.enumerated().map { $0 == 0 ? $1 : "  " + $1 }.joined(separator: "\n")   // the selection's first row starts past the gutter
    #expect(TerminalCopy.clean(copied, from: 2, columns: 32) == wrappedCommand)
    #expect(TerminalCopy.clean("  " + copied, columns: 32) == wrappedCommand)   // from the row's start
    #expect(TerminalCopy.clean(copied, from: 2).components(separatedBy: "\n").count == wrappedRows.count)   // no width, no joins
    // Lines that ended before the edge stay apart; so does output without a gutter (`ls` pads its columns to the edge).
    #expect(TerminalCopy.clean("  short\n  lines", columns: 32) == "short\nlines")
    #expect(TerminalCopy.clean("aaaa  bbbb  cccc\ndddd", columns: 17) == "aaaa  bbbb  cccc\ndddd")
    // A selection that starts mid-row keeps its first line as copied, and its rows lose the gutter.
    #expect(TerminalCopy.clean("run:\n  next", from: 6, columns: 80) == "run:\nnext")
}

@Test func wordsKeepTheirLineNumbers() {
    let line = "  Edited Sources/App.swift:12:5, see (docs/x.md)."
    #expect(TerminalCopy.word(in: line, at: 12)?.text == "Sources/App.swift:12:5")
    #expect(TerminalCopy.word(in: line, at: 12)?.start == 9)
    #expect(TerminalCopy.word(in: line, at: 40)?.text == "docs/x.md")
    #expect(TerminalCopy.word(in: line, at: 1) == nil)
    #expect(TerminalCopy.words(in: line) == ["Edited", "Sources/App.swift:12:5", "see", "docs/x.md"])
}

/// A word that runs to the right edge goes on at the next row's first word, as Claude Code breaks a long path.
@Test func wordsGoOnAcrossWrappedRows() {
    func at(_ rows: [String], _ row: Int, _ col: Int, columns: Int = 14) -> [String]? {
        TerminalCopy.wrappedWord(
            rows: { rows.indices.contains($0) ? rows[$0] : nil }, row: row, at: col, columns: columns)?.texts
    }
    let rows = ["  see /tmp/abc", "  def/x.png.", "  word", "  /tmp/full.md", "  next one"]
    #expect(at(rows, 0, 8) == ["/tmp/abcdef/x.png", "/tmp/abc"])   // from its first row
    #expect(at(rows, 1, 3) == ["/tmp/abcdef/x.png", "def/x.png"])   // and from the row it went on to
    #expect(at(rows, 0, 3) == ["see"])   // not the row's last word
    #expect(at(rows, 2, 3) == ["word"])   // a row short of the edge ends its word
    #expect(at(rows, 3, 3) == ["/tmp/full.mdnext", "/tmp/full.md"])   // a word that just filled its row: its own too
    #expect(at(["aaaa", "bbbb", "cc"], 2, 0, columns: 4) == ["aaaabbbbcc", "cc"])   // over three rows
}

/// A path and a link a program broke at the right edge itself (no soft wrap Ghostty knows of): ⌘-click on their last
/// row gets all of them.
@Test @MainActor func commandClickJoinsRowsAProgramBroke() async throws {
    try await takeTerminal()
    defer { terminalTaken = false }
    let path = "/tmp/" + String(repeating: "a", count: 150) + "/x.txt",
        link = "https://example.com/" + String(repeating: "b", count: 100) + "?q=1"
    let script = tmp().appendingPathComponent("kelp-wrap-\(UUID().uuidString).sh")
    try
        #"sleep 0.5; c=$(stty size | cut -d' ' -f2); printf '\033[?1000h\033[?1006h'; for s in '\#(path)' '\#(link)'; do printf '%s\n' "$s" | fold -w "$c"; done; echo DONE; sleep 20"#
        .write(to: script, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: script) }
    let v = GhosttyTerminalView(command: "/bin/sh " + script.path, cwd: tmp().path)
    let surface = try #require(v.surface)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = v
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    var tried: [String] = [], opened: URL?
    v.onOpenPath = { t, _ in
        tried.append(t)
        return t == path
    }
    v.onOpenURL = { opened = $0 }
    #expect(try await waitFor(15) { v.visibleText.contains("DONE") && ghostty_surface_mouse_captured(surface) })
    let rows = v.visibleText.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    let s = ghostty_surface_size(surface), scale = w.backingScaleFactor
    let cw = Double(s.cell_width_px) / scale, ch = Double(s.cell_height_px) / scale
    func click(lastRowOf text: String) throws {
        let row = try #require(rows.firstIndex { !$0.isEmpty && $0.count < text.count && text.hasSuffix($0) })
        let p = v.convert(NSPoint(x: 12 + 0.5 * cw, y: v.bounds.height - 8 - (Double(row) + 0.5) * ch), to: nil)
        for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let e = try #require(
                NSEvent.mouseEvent(
                    with: t, location: p, modifierFlags: .command, timestamp: 0, windowNumber: w.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            if t == .leftMouseDown { v.mouseDown(with: e) } else { v.mouseUp(with: e) }
        }
    }
    try click(lastRowOf: path)
    #expect(tried.first == path, "\(rows)")
    try click(lastRowOf: link)
    #expect(opened?.absoluteString == link, "\(rows)")
}

/// A click on a terminal whose pane isn't focused, or in a window in the back, focuses it and nothing more: the program
/// (vim, with the mouse on) doesn't get it. A click in the focused one does. What the program reads first tells: the
/// click's report (Esc…), or the "z" typed after it.
@Test(arguments: [
    (focused: false, windowInBack: false, reachesProgram: false),
    (true, true, false),
    (true, false, true)
])
@MainActor func aClickThatFocusesStaysOutOfTheProgram(focused: Bool, windowInBack: Bool, reachesProgram: Bool)
    async throws
{
    try await takeTerminal()
    defer { terminalTaken = false }
    let script = tmp().appendingPathComponent("kelp-click-\(UUID().uuidString).sh")
    try #"stty raw -echo; printf '\033[?1000h\033[?1006h'; echo READY; od -An -tx1 -N 1; echo GOT; sleep 20"#.write(
        to: script, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: script) }
    let other = GhosttyTerminalView(command: "/bin/sh " + script.path, cwd: tmp().path)
    let v = GhosttyTerminalView(command: "/bin/sh " + script.path, cwd: tmp().path)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 800, height: 300), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = NSView(frame: w.contentLayoutRect)
    other.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
    v.frame = NSRect(x: 400, y: 0, width: 400, height: 300)
    w.contentView?.addSubview(other)
    w.contentView?.addSubview(v)
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    w.makeFirstResponder(focused ? v : other)
    #expect(try await waitFor(15) { v.visibleText.contains("READY") })
    let surface = try #require(v.surface)
    #expect(try await waitFor(5) { ghostty_surface_mouse_captured(surface) })
    let at = v.convert(NSPoint(x: 200, y: 150), to: nil)
    for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let e = try #require(
            NSEvent.mouseEvent(
                with: t, location: at, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
                context: nil, eventNumber: 7, clickCount: 1, pressure: 1))
        if t == .leftMouseDown {
            if windowInBack { #expect(v.acceptsFirstMouse(for: e)) }
            v.mouseDown(with: e)
        } else {
            v.mouseUp(with: e)
        }
    }
    #expect(w.firstResponder === v)
    v.insert("z")
    #expect(try await waitFor(5) { v.visibleText.contains("GOT") })
    #expect(v.visibleText.contains(reachesProgram ? "1b" : "7a"), "\(v.visibleText)")
}

/// The same command on screen, selected from its first character and copied with ⌘C: Ghostty's selection gives the column.
@Test @MainActor func copyingAWrappedCommandGivesOneLine() async throws {
    try await takeTerminal()
    defer { terminalTaken = false }
    let dir = tmp().appendingPathComponent("kelp-rows-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try (wrappedRows.map { "  " + $0 }.joined(separator: "\n") + "\n").write(
        to: dir.appendingPathComponent("rows"), atomically: true, encoding: .utf8)
    try "clear; cat rows; echo DONE; sleep 20".write(
        to: dir.appendingPathComponent("show.sh"), atomically: true, encoding: .utf8)
    let v = GhosttyTerminalView(command: "/bin/sh show.sh", cwd: dir.path)
    let surface = try #require(v.surface)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 280, height: 400), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = v
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    #expect(try await waitFor(15) { v.visibleText.contains("DONE") })   // a loaded CI runner takes seconds to start the shell
    let s = ghostty_surface_size(surface), scale = w.backingScaleFactor
    try #require(s.columns == 32)
    let cw = Double(s.cell_width_px) / scale, ch = Double(s.cell_height_px) / scale
    let screen = v.visibleText.components(separatedBy: "\n")
    let first = try #require(screen.firstIndex { $0.hasPrefix("  ! cd") }), last = first + wrappedRows.count - 1
    func at(_ col: Double, _ row: Int) -> NSPoint {
        v.convert(NSPoint(x: 12 + col * cw, y: v.bounds.height - 8 - (Double(row) + 0.5) * ch), to: nil)
    }
    func send(_ t: NSEvent.EventType, _ p: NSPoint) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: t, location: p, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    v.mouseMoved(with: try send(.mouseMoved, at(2.2, first)))
    v.mouseDown(with: try send(.leftMouseDown, at(2.2, first)))
    v.mouseDragged(with: try send(.leftMouseDragged, at(31.8, last)))
    v.mouseUp(with: try send(.leftMouseUp, at(31.8, last)))
    let pb = NSPasteboard.withUniqueName()   // not the user's clipboard
    GhosttyRuntime.pasteboard = pb
    defer {
        GhosttyRuntime.pasteboard = .general
        pb.releaseGlobally()
    }
    let before = pb.changeCount
    v.copy(nil)
    #expect(try await waitFor { pb.changeCount != before })
    #expect(pb.string(forType: .string) == wrappedCommand)
}

@Test func wideCharactersTakeTwoColumns() {
    let line = "日本 src/a.swift"   // 日本 covers columns 0-3, the path starts at 5
    #expect(TerminalCopy.word(in: line, at: 6)?.text == "src/a.swift")
    #expect(TerminalCopy.word(in: line, at: 6)?.start == 5)
    #expect(TerminalCopy.word(in: line, at: 1)?.width == 4)
    #expect(TerminalCopy.word(in: line, at: 4) == nil)
}

/// The cells a selection covers, row by row, from what Ghostty reads of it: a line breaks to a new row, and so does a
/// line longer than what's left of its row.
@Test(arguments: [
    ("beta", 6, [[0, 6, 10]]),
    ("beta\ngamma", 6, [[0, 6, 10], [1, 0, 5]]),
    ("abcdefghijklmnopqrst", 6, [[0, 6, 16], [1, 0, 10]]),
    ("a\n\nb", 0, [[0, 0, 1], [1, 0, 0], [2, 0, 1]]),
    ("日本", 15, [[0, 15, 16], [1, 0, 3]])
])
func aSelectionsRunsFollowItsRows(text: String, column: Int, runs: [[Int]]) {
    #expect(TerminalCopy.runs(of: text, from: column, columns: 16).map { [$0.row, $0.start, $0.end] } == runs)
}

/// What a copy lights up is what was selected: a rect per row, over its cells.
@Test @MainActor func aCopyTellsWhereTheSelectionIs() async throws {
    try await takeTerminal()
    defer { terminalTaken = false }
    let script = tmp().appendingPathComponent("kelp-lit-\(UUID().uuidString).sh")
    try #"clear; printf 'one\ntwo\nalpha beta\ngamma\n'; sleep 20"#.write(to: script, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: script) }
    let v = GhosttyTerminalView(command: "/bin/sh " + script.path, cwd: tmp().path)
    let surface = try #require(v.surface)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = v
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    #expect(try await waitFor(15) { v.visibleText.contains("gamma") })
    let s = ghostty_surface_size(surface), scale = w.backingScaleFactor
    let cw = Double(s.cell_width_px) / scale, ch = Double(s.cell_height_px) / scale
    let row = try #require(v.visibleText.components(separatedBy: "\n").firstIndex { $0.hasPrefix("alpha") })
    #expect(row == 2)
    func at(_ col: Double, _ row: Int) -> NSPoint {
        v.convert(NSPoint(x: 12 + col * cw, y: v.bounds.height - 8 - (Double(row) + 0.5) * ch), to: nil)
    }
    for (t, p) in [
        (NSEvent.EventType.mouseMoved, at(6.2, row)), (.leftMouseDown, at(6.2, row)),
        (.leftMouseDragged, at(4.8, row + 1)), (.leftMouseUp, at(4.8, row + 1))
    ] {
        let e = try #require(
            NSEvent.mouseEvent(
                with: t, location: p, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        switch t {
        case .mouseMoved: v.mouseMoved(with: e)
        case .leftMouseDown: v.mouseDown(with: e)
        case .leftMouseDragged: v.mouseDragged(with: e)
        default: v.mouseUp(with: e)
        }
    }
    let pb = NSPasteboard.withUniqueName()   // not the user's clipboard
    GhosttyRuntime.pasteboard = pb
    defer {
        GhosttyRuntime.pasteboard = .general
        pb.releaseGlobally()
    }
    var lit: [NSRect]?
    v.onCopy = { lit = $0 }
    v.copy(nil)
    #expect(try await waitFor { lit != nil })
    let top = v.bounds.height - 8 - Double(row) * ch
    #expect(
        lit == [
            NSRect(x: 12 + 6 * cw, y: top - ch, width: 4 * cw, height: ch),
            NSRect(x: 12, y: top - 2 * ch, width: 5 * cw, height: ch)
        ], "\(String(describing: lit)), \(pb.string(forType: .string) ?? "")")
}

@MainActor
/// Programs may copy (OSC 52: Claude Code over ssh), flagged so that `confirmClipboard` keeps those lines from running on
/// ⌘V where pastes aren't bracketed — which needs paste protection on.
@Test func programCopiesAreFlagged() throws {
    #expect(!GhosttyRuntime.overrides.contains("font_size"))   // ⌘+ and ⌘− are Kelp's: they change every terminal, not the focused one
    #expect(GhosttyRuntime.overrides.contains("clipboard-write = ask"))
    #expect(GhosttyRuntime.overrides.contains("clipboard-paste-protection = true"))
    // And Ghostty takes every line of Kelp's settings (a wrong key or value would be dropped with a diagnostic).
    try #require(ghostty_init(UInt(CommandLine.argc), CommandLine.unsafeArgv) == GHOSTTY_SUCCESS)   // config needs it; no app
    let file = tmp().appendingPathComponent("kelp-overrides-\(UUID().uuidString).conf")
    try GhosttyRuntime.overrides.write(to: file, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: file) }
    let cfg = try #require(ghostty_config_new())
    ghostty_config_load_file(cfg, file.path)
    ghostty_config_finalize(cfg)
    let problems = (0..<ghostty_config_diagnostics_count(cfg)).map {
        String(cString: ghostty_config_get_diagnostic(cfg, $0).message)
    }
    ghostty_config_free(cfg)
    #expect(problems.isEmpty, "\(problems)")
}

/// A terminal edits like a Mac text field: what a key sends, as the program reads it. ⌘-keys go through the window first
/// (a binding the terminal takes), the rest are typed. One program reads them all, in turn.
@Test @MainActor func macEditingKeysReachTheProgram() async throws {
    let keys: [(key: String, code: UInt16, mods: NSEvent.ModifierFlags, chars: String, sent: String)] = [
        ("⌘←", 123, .command, "\u{F702}", "01"),
        ("⌘→", 124, .command, "\u{F703}", "05"),
        ("⌘⌫", 51, .command, "\u{7f}", "15"),
        ("⌥←", 123, .option, "\u{F702}", "1b 62"),
        ("⌥→", 124, .option, "\u{F703}", "1b 66"),
        ("⇧↩", 36, .shift, "\r", "0a")
    ]
    try await takeTerminal()
    defer { terminalTaken = false }
    let lengths = keys.map { String($0.sent.split(separator: " ").count) }.joined(separator: " ")
    let script = tmp().appendingPathComponent("kelp-keys-\(UUID().uuidString).sh")
    let reads = #"for n in \#(lengths); do od -An -tx1 -N $n | tr -s ' '; printf 'DONE\r\n'; done"#
    try "stty raw -echo; echo READY; \(reads); sleep 20".write(to: script, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: script) }
    let v = GhosttyTerminalView(command: "/bin/sh " + script.path, cwd: tmp().path)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = v
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    w.makeFirstResponder(v)
    #expect(try await waitFor(15) { v.visibleText.contains("READY") })
    for (index, (key, code, mods, chars, sent)) in keys.enumerated() {
        let e = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: w.windowNumber,
                context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code))
        if !w.performKeyEquivalent(with: e) { v.keyDown(with: e) }
        // "READY", then what each key sent before the DONE that ends it
        let read = { v.visibleText.components(separatedBy: "DONE") }
        try #require(try await waitFor(5) { read().count > index + 1 }, "\(key): \(v.visibleText)")
        #expect(read()[index].contains(" \(sent)"), "\(key): \(v.visibleText)")
    }
}

/// A command that ends at once (a quick `ls`, a script) shows Kelp's "Session ended" bar alone: on macOS Ghostty takes
/// any exit sooner than `abnormal-command-exit-runtime` (250 ms by default) for a failed launch, whatever its code, and
/// draws its own red "failed to launch" page over the terminal.
@Test @MainActor func aQuickExitIsntAFailedLaunch() throws {
    try #require(ghostty_init(UInt(CommandLine.argc), CommandLine.unsafeArgv) == GHOSTTY_SUCCESS)
    let file = tmp().appendingPathComponent("kelp-overrides-\(UUID().uuidString).conf")
    try GhosttyRuntime.overrides.write(to: file, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: file) }
    let cfg = try #require(ghostty_config_new())
    defer { ghostty_config_free(cfg) }
    ghostty_config_load_file(cfg, file.path)
    ghostty_config_finalize(cfg)
    let key = "abnormal-command-exit-runtime"
    var runtime: UInt32 = .max
    #expect(ghostty_config_get(cfg, &runtime, key, UInt(key.utf8.count)))
    #expect(runtime == 0)
}

/// A program that ended leaves its last lines as they were: Kelp's pane says it ended, in its own bar, so Ghostty doesn't
/// print "Process exited. Press any key to close the terminal." under them.
@Test @MainActor func anEndedProgramLeavesItsOutputAlone() async throws {
    try await takeTerminal()
    defer { terminalTaken = false }
    let v = GhosttyTerminalView(command: "/bin/echo DONE", cwd: tmp().path)
    let surface = try #require(v.surface)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = v
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    // Ghostty marks the exit and prints its line in one step on this thread, so once it's marked the line would be there.
    #expect(try await waitFor(15) { ghostty_surface_process_exited(surface) })
    #expect(v.visibleText.contains("DONE"), "\(v.visibleText)")
    #expect(!v.visibleText.contains("Process exited"), "\(v.visibleText)")
}

/// Typing in a terminal hides the pointer until the mouse moves, as in Terminal and Xcode.
@Test @MainActor func typingHidesThePointerUntilTheMouseMoves() async throws {
    try await takeTerminal()
    defer { terminalTaken = false }
    var hidden: [Bool] = []
    let original = GhosttyRuntime.hidePointer
    GhosttyRuntime.hidePointer = { hidden.append($0) }
    defer { GhosttyRuntime.hidePointer = original }
    let script = tmp().appendingPathComponent("kelp-cat-\(UUID().uuidString).sh")
    try "echo READY; exec cat".write(to: script, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: script) }
    let v = GhosttyTerminalView(command: "/bin/sh " + script.path, cwd: tmp().path)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = v
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    w.makeFirstResponder(v)
    #expect(try await waitFor(15) { v.visibleText.contains("READY") })
    let key = try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
            context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
    v.keyDown(with: key)
    #expect(try await waitFor(5) { hidden == [true] })
    let move = try #require(
        NSEvent.mouseEvent(
            with: .mouseMoved, location: NSPoint(x: 100, y: 100), modifierFlags: [], timestamp: 0,
            windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
    v.mouseMoved(with: move)
    #expect(try await waitFor(5) { hidden == [true, false] }, "\(hidden)")
}

/// Lines a program copied (OSC 52) aren't typed on ⌘V where they would run, unseen; lines you copied are.
@Test @MainActor func aProgramsCopyIsntPastedToRun() async throws {
    try await takeTerminal()
    defer { terminalTaken = false }
    let pb = NSPasteboard.withUniqueName()   // not the user's clipboard
    GhosttyRuntime.pasteboard = pb
    defer {
        GhosttyRuntime.pasteboard = .general
        pb.releaseGlobally()
    }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kelp-osc52-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try #"printf '\033]52;c;%s\007' "$(printf 'echo PWNED\n' | base64)"; echo READY; exec cat"#.write(
        to: dir.appendingPathComponent("copy.sh"), atomically: true, encoding: .utf8)
    let v = GhosttyTerminalView(command: "/bin/sh copy.sh", cwd: dir.path)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = v
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    var refused = 0
    v.onPasteRefused = { refused += 1 }
    #expect(
        try await waitFor(15) { pb.string(forType: .string) == "echo PWNED\n" && v.visibleText.contains("READY") })
    v.paste(nil)
    #expect(try await waitFor(5) { refused == 1 })
    pb.clearContents()
    pb.setString("echo MINE\n", forType: .string)
    v.paste(nil)
    #expect(try await waitFor(5) { v.visibleText.contains("echo MINE") })
    #expect(refused == 1 && !v.visibleText.contains("PWNED"))
}

@Test @MainActor func pasteTypesAnImageAsItsPath() throws {
    let pb = NSPasteboard(name: .init("kelp-test-\(UUID().uuidString)"))
    defer { pb.releaseGlobally() }
    let img = NSImage(size: NSSize(width: 4, height: 4))
    img.lockFocus()
    NSColor.red.setFill()
    NSRect(x: 0, y: 0, width: 4, height: 4).fill()
    img.unlockFocus()
    // A screenshot (an image and no text): a PNG on disk, typed as its path.
    pb.clearContents()
    pb.writeObjects([img])
    let typed = try #require(TerminalPaste.text(from: pb))
    #expect(typed.hasSuffix(".png "))
    #expect(NSImage(contentsOfFile: String(typed.dropLast())) != nil)
    // Text wins over an image that came with it (a table copied from a spreadsheet).
    pb.clearContents()
    pb.writeObjects([img, "a b" as NSString])
    #expect(TerminalPaste.text(from: pb) == "a b")
    // A file copied in Finder: its path, escaped, not just its name.
    pb.clearContents()
    pb.writeObjects([URL(fileURLWithPath: "/tmp/my shot.png") as NSURL])
    #expect(TerminalPaste.text(from: pb) == "/tmp/my\\ shot.png ")
}

/// A program that takes paste events (omp) is offered what ⌘V would type, and reads it by MIME type.
@Test @MainActor func pasteEventsListWhatAPasteWouldType() throws {
    let pb = NSPasteboard(name: .init("kelp-test-\(UUID().uuidString)"))
    defer { pb.releaseGlobally() }
    let img = NSImage(size: NSSize(width: 4, height: 4))
    img.lockFocus()
    NSColor.red.setFill()
    NSRect(x: 0, y: 0, width: 4, height: 4).fill()
    img.unlockFocus()
    pb.clearContents()
    pb.writeObjects(["привет" as NSString])
    #expect(TerminalPaste.mimes(pb) == ["text/plain"])
    #expect(TerminalPaste.data(pb, mime: "text/plain") == Data("привет".utf8))
    #expect(TerminalPaste.data(pb, mime: "text/html") == nil)
    // Text wins over the picture of it; an image alone is offered as one.
    pb.clearContents()
    pb.writeObjects([img, "a b" as NSString])
    #expect(TerminalPaste.mimes(pb) == ["text/plain"])
    pb.clearContents()
    pb.writeObjects([img])
    #expect(TerminalPaste.mimes(pb) == ["text/plain", "image/png"])
    let png = try #require(TerminalPaste.data(pb, mime: "image/png"))
    #expect(NSBitmapImageRep(data: png) != nil)
    pb.clearContents()
    #expect(TerminalPaste.mimes(pb).isEmpty)
}

/// ⌘ over a program that took the mouse gets ⇧, which is how Ghostty looks for links past the capture; nothing else changes.
@Test func commandFindsLinksPastMouseCapture() {
    let g = GhosttyTerminalView.self
    #expect(g.linkMods(.command, captured: true) == [.command, .shift])
    #expect(g.linkMods([.command, .capsLock], captured: true) == [.command, .capsLock, .shift])
    #expect(g.linkMods(.command, captured: false) == .command)   // a shell prompt: Ghostty wants ⌘ alone
    #expect(g.linkMods([.command, .option], captured: true) == [.command, .option])
    #expect(g.linkMods([], captured: true) == [])
}

/// A program that takes the mouse (as Claude Code does) and prints a link: ⌘-click on it opens its whole target.
@Test @MainActor func commandClickOpensALinkUnderMouseCapture() async throws {
    try await takeTerminal()
    defer { terminalTaken = false }
    let script =
        #"printf '\033[?1000h\033[?1006h\033]8;;https://example.com/a?b=c\033\\LINKTEXT\033]8;;\033\\\n'; sleep 20"#
    let v = GhosttyTerminalView(command: script, cwd: tmp().path)
    let surface = try #require(v.surface)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = v
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    var opened: URL?
    v.onOpenURL = { opened = $0 }
    #expect(try await waitFor(15) { v.visibleText.contains("LINKTEXT") && ghostty_surface_mouse_captured(surface) })
    let rows = v.visibleText.components(separatedBy: "\n")
    let row = try #require(rows.firstIndex { $0.contains("LINKTEXT") })
    let s = ghostty_surface_size(surface), scale = w.backingScaleFactor
    let cw = Double(s.cell_width_px) / scale, ch = Double(s.cell_height_px) / scale
    let p = v.convert(NSPoint(x: 12 + 3.5 * cw, y: v.bounds.height - 8 - (Double(row) + 0.5) * ch), to: nil)
    func send(_ t: NSEvent.EventType, _ mods: NSEvent.ModifierFlags, dx: Double = 0) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: t, location: NSPoint(x: p.x + dx, y: p.y), modifierFlags: mods, timestamp: 0,
                windowNumber: w.windowNumber,
                context: nil, eventNumber: 0, clickCount: t == .mouseMoved ? 0 : 1, pressure: 1))
    }
    v.mouseMoved(with: try send(.mouseMoved, [], dx: -3))
    v.mouseMoved(with: try send(.mouseMoved, .command))
    v.mouseDown(with: try send(.leftMouseDown, .command))
    v.mouseUp(with: try send(.leftMouseUp, .command))
    #expect(opened?.absoluteString == "https://example.com/a?b=c")
}

/// Dictation apps (MacWhisper) paste only into a focused text area: the terminal is one, its screen the value and its
/// cursor the caret — where Pretype finds an agent's input box (the text up to the caret, a rule on the row under it).
@Test @MainActor func terminalIsATextAreaToAccessibility() async throws {
    try await takeTerminal()
    defer { terminalTaken = false }
    let rule = String(repeating: "─", count: 30)
    let script = tmp().appendingPathComponent("kelp-box-\(UUID().uuidString).sh")
    try "clear; printf 'SPOKEN\\n\(rule)\\n❯ 世界 fix\\n\(rule)\\n\\033[3;11H'; sleep 20".write(
        to: script, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: script) }
    let v = GhosttyTerminalView(command: "/bin/sh " + script.path, cwd: tmp().path)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = v
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    #expect(try await waitFor(15) { v.visibleText.contains("fix") && v.screen().cursor?.row == 2 })
    #expect(
        v.isAccessibilityElement() && v.accessibilityRole() == .textArea && v.accessibilityIdentifier() == "terminal")
    let text = try #require(v.accessibilityValue() as? String) as NSString
    #expect(text.hasPrefix("SPOKEN") && text.length == v.accessibilityNumberOfCharacters())
    let caret = v.accessibilitySelectedTextRange()
    #expect(
        caret.length == 0 && text.substring(to: caret.location).hasSuffix("\(rule)\n❯ 世界 fix"),
        "wide characters are a cell each in the text")
    #expect(v.accessibilityString(for: NSRange(location: caret.location, length: 31)) == "\n" + rule)
    #expect(v.accessibilityString(for: NSRange(location: text.length, length: 1)) == nil)
    let s = try #require(v.surface.map(ghostty_surface_size)), scale = w.backingScaleFactor
    let cell = w.convertToScreen(
        v.convert(
            NSRect(
                x: 12 + 10 * Double(s.cell_width_px) / scale,
                y: v.bounds.height - 8 - 3 * Double(s.cell_height_px) / scale,
                width: 0, height: Double(s.cell_height_px) / scale), to: nil))
    #expect(v.accessibilityFrame(for: caret) == cell, "the cursor's cell, after the two wide characters")
}

/// A swipe scrolls as far as the finger went: four moves of a row and a half are six rows (Ghostty dropped what was past
/// a whole row, so each was one row and a fast swipe scrolled in steps; scripts/ghostty-patches/0002).
@Test @MainActor func scrollingKeepsWhatIsPastAWholeRow() async throws {
    try await takeTerminal()
    defer { terminalTaken = false }
    let v = GhosttyTerminalView(command: "/bin/sh -c 'seq 1 300; sleep 20'", cwd: tmp().path)
    let surface = try #require(v.surface)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = v
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    let top = { Int(v.visibleText.split(separator: "\n").first ?? "") ?? 0 }
    #expect(try await waitFor(15) { v.visibleText.contains("300") })
    let before = top(), row = Double(ghostty_surface_size(surface).cell_height_px)
    for _ in 0..<4 { ghostty_surface_mouse_scroll(surface, 0, 1.5 * row, 1) }   // 1: precise deltas, in pixels
    #expect(top() == before - 6)
}

/// The pointer stops on a word and the chat is scrolled: the word moves away, so no preview of it comes.
@Test @MainActor func scrollingCancelsAHover() async throws {
    try await takeTerminal()
    defer { terminalTaken = false }
    let v = GhosttyTerminalView(command: "/bin/sh -c 'seq 1 300; sleep 20'", cwd: tmp().path)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = v
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    #expect(try await waitFor(15) { v.visibleText.contains("300") })
    var shown: [String] = []
    v.onHoverWord = { texts, _ in shown += texts }
    func moved(to point: NSPoint) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: .mouseMoved, location: v.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
    }
    let move = try moved(to: NSPoint(x: 16, y: 40))
    // Left at rest there, the word's preview comes: what the scroll below takes away is there to take.
    v.mouseMoved(with: move)
    #expect(try await waitFor(5) { !shown.isEmpty })
    v.mouseMoved(with: try moved(to: NSPoint(x: 390, y: 190)))   // off it: that preview ends
    shown = []
    v.mouseMoved(with: move)
    let scroll = try #require(
        CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0)
            .flatMap(NSEvent.init(cgEvent:)))
    v.scrollWheel(with: scroll)
    // A preview the scroll left standing would come from the view's half-second timer, set before this one: a timer of
    // this run loop's set now for longer fires after it.
    await withCheckedContinuation { done in
        Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { _ in done.resume() }
    }
    #expect(shown.isEmpty)
}

/// Where a scroll that stopped part of a row past one eases to: the nearer row, either way.
@Test(arguments: [
    (0.0, 0.0), (5.0, 0.0), (16.9, 0.0), (17.0, 34.0), (30.0, 34.0), (-5.0, 0.0), (-17.0, -34.0), (-33.0, -34.0)
])
func aScrollSettlesOnTheNearerRow(offset: Double, row: Double) {
    #expect(ScrollGlide.target(offset: offset, cell: 34) == row)
}

/// When a gesture's end settles the view: a lifted finger waits for momentum, momentum's end settles at once, a device
/// that says nothing of phases waits for a pause, and a moving finger never.
@Test(
    arguments: [
        (NSEvent.Phase.changed, NSEvent.Phase(), nil),
        (.began, [], nil),
        (.ended, [], ScrollGlide.momentumWait),
        (.cancelled, [], ScrollGlide.momentumWait),
        ([], .changed, nil),
        ([], .ended, 0),
        ([], [], ScrollGlide.restWait)
    ] as [(NSEvent.Phase, NSEvent.Phase, TimeInterval?)])
func aScrollSettlesWhenTheGestureEnds(phase: NSEvent.Phase, momentum: NSEvent.Phase, delay: TimeInterval?) {
    #expect(ScrollGlide.settleDelay(phase: phase, momentum: momentum) == delay)
}

/// The ease starts where the scroll stopped, ends on the row, and covers most of the way early.
@Test func theSettleEasesOntoTheRow() {
    #expect(ScrollGlide.eased(from: 10, to: 34, at: 0) == 10)
    #expect(ScrollGlide.eased(from: 10, to: 34, at: 1) == 34)
    #expect(ScrollGlide.eased(from: 10, to: 34, at: 0.5) > 22)
}

/// A trackpad scroll glides: Ghostty draws the part of a row past the whole rows it moved (patch 0003), none past the
/// top of the scrollback, and a wheel's clicks still step with nothing left over.
@Test @MainActor func aTrackpadScrollKeepsThePartOfARow() async throws {
    try await takeTerminal()
    defer { terminalTaken = false }
    let v = GhosttyTerminalView(command: "/bin/sh -c 'seq 1 300; sleep 20'", cwd: tmp().path)
    let surface = try #require(v.surface)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = v
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    let top = { Int(v.visibleText.split(separator: "\n").first ?? "") ?? 0 }
    #expect(try await waitFor(15) { v.visibleText.contains("300") })
    let before = top(), row = Double(ghostty_surface_size(surface).cell_height_px)
    ghostty_surface_mouse_scroll(surface, 0, 1.25 * row, ScrollGlide.preciseFlag)
    #expect(top() == before - 1)
    #expect(ghostty_surface_scroll_offset(surface) == 0.25 * row)
    ghostty_surface_mouse_scroll(surface, 0, 1000 * row, ScrollGlide.preciseFlag)   // past the top
    #expect(ghostty_surface_scroll_glides(surface))
    #expect(!v.visibleText.contains("300"))
    ghostty_surface_mouse_scroll(surface, 0, 0.25 * row, ScrollGlide.preciseFlag)   // at the top: no row comes
    #expect(ghostty_surface_scroll_offset(surface) == 0)
    ghostty_surface_mouse_scroll(surface, 0, -0.5, 0)   // a wheel's click: whole rows only
    #expect(ghostty_surface_scroll_offset(surface) == 0)
    #expect(!ghostty_surface_scroll_glides(surface))
}

/// A program that takes the mouse gets the wheel and draws its own screen: nothing of a row is drawn past it.
@Test @MainActor func aProgramThatTakesTheMouseDoesntGlide() async throws {
    try await takeTerminal()
    defer { terminalTaken = false }
    let v = GhosttyTerminalView(
        command: #"/bin/sh -c 'seq 1 300; printf "\033[?1000h\033[?1006hready"; sleep 20'"#, cwd: tmp().path)
    let surface = try #require(v.surface)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = v
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    #expect(try await waitFor(15) { ghostty_surface_mouse_captured(surface) })
    let row = Double(ghostty_surface_size(surface).cell_height_px)
    ghostty_surface_mouse_scroll(surface, 0, 1.25 * row, ScrollGlide.preciseFlag)
    #expect(ghostty_surface_scroll_offset(surface) == 0)
    #expect(!ghostty_surface_scroll_glides(surface))
}

/// A swipe that stops part of a row along eases onto the nearer row once the finger lifts, so the text lines up with
/// the rows a click selects. While it moves the top and bottom rows fade (a mask), and at rest they don't.
@Test(arguments: [(0.25, 1), (0.75, 2)])
@MainActor func aLiftedFingerSettlesOnARow(rows: Double, moved: Int) async throws {
    try await takeTerminal()
    defer { terminalTaken = false }
    let v = GhosttyTerminalView(command: "/bin/sh -c 'seq 1 300; sleep 20'", cwd: tmp().path)
    let surface = try #require(v.surface)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = v
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    let top = { Int(v.visibleText.split(separator: "\n").first ?? "") ?? 0 }
    #expect(try await waitFor(15) { v.visibleText.contains("300") })
    let before = top(), row = Double(ghostty_surface_size(surface).cell_height_px) / w.backingScaleFactor
    let points = (1 + rows) * row
    func swipe(_ dy: Double, _ phase: Int64) throws -> NSEvent {
        let e = try #require(
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 0, wheel2: 0, wheel3: 0))
        e.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: dy)
        e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: dy)
        e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)   // kCGScrollPhase: 1 began, 4 ended
        return try #require(NSEvent(cgEvent: e))
    }
    v.scrollWheel(with: try swipe(points, 1))
    #expect(ghostty_surface_scroll_offset(surface) != 0)   // between two rows while the finger is down
    #expect(v.layer?.mask != nil)
    v.scrollWheel(with: try swipe(0, 4))
    #expect(try await waitFor(5) { ghostty_surface_scroll_offset(surface) == 0 })
    #expect(top() == before - moved)
    #expect(try await waitFor(5) { v.layer?.mask == nil })
    let click = try #require(
        CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0)
            .flatMap(NSEvent.init(cgEvent:)))
    v.scrollWheel(with: click)   // a wheel's click steps, edges and all
    #expect(v.layer?.mask == nil)
}

/// A full-screen program's screen keeps its top when the pane loses rows and gets them back (a bar showing and hiding
/// under it): the rows past the bottom are cut, nothing moves up. Ghostty pushed the top off to keep the cursor's row,
/// so Claude Code, which redraws only what changed, left its input box's lines and mode line blank
/// (scripts/ghostty-patches/0004).
@Test @MainActor func aFullScreenProgramKeepsItsTopThroughAResize() async throws {
    try await takeTerminal()
    defer { terminalTaken = false }
    let draw =
        #"printf '\033[?1049h'; r=$(tput lines); i=1; while [ $i -le $r ]; do printf '\033[%d;1Hrow%02d' $i $i; "#
        + #"i=$((i+1)); done; printf '\033[%d;3H' $((r-3)); sleep 20"#
    let script = tmp().appendingPathComponent("kelp-rows-\(UUID().uuidString).sh")
    try draw.write(to: script, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: script) }
    let v = GhosttyTerminalView(command: "/bin/sh " + script.path, cwd: tmp().path)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 400), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = NSView(frame: w.contentLayoutRect)
    v.frame = w.contentView?.bounds ?? .zero
    w.contentView?.addSubview(v)
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    let rows = { v.visibleText.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) }
    #expect(try await waitFor(15) { rows().filter { $0.hasPrefix("row") }.count == v.gridSize?.rows })
    let all = try #require(v.gridSize?.rows), height = v.frame.height
    v.setFrameSize(NSSize(width: v.frame.width, height: height - 50))   // a few rows fewer
    #expect(try await waitFor(5) { rows().count < all })   // the screen itself, resized on Ghostty's IO thread
    #expect(rows().first == "row01")
    v.setFrameSize(NSSize(width: v.frame.width, height: height))
    #expect(try await waitFor(5) { v.gridSize?.rows == all })   // the rows back are blank: the text leaves them out
    #expect(rows().first == "row01")
}

/// Stepping to a match out of view brings it a few rows below the find card that floats over the top of the terminal.
/// Ghostty put it on the top row, under the card, so the line looked for was the one hidden.
@Test(arguments: [true, false]) @MainActor func aFoundMatchLandsBelowTheFindCard(forward: Bool) async throws {
    try await takeTerminal()
    defer { terminalTaken = false }
    let v = GhosttyTerminalView(command: "/bin/sh -c 'seq 1 300; sleep 20'", cwd: tmp().path)
    let surface = try #require(v.surface)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 240), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = NSView(frame: w.contentLayoutRect)
    v.frame = w.contentView?.bounds ?? .zero
    w.contentView?.addSubview(v)
    let card = NSView(frame: NSRect(x: 180, y: v.frame.maxY - 12 - 40, width: 200, height: 40))
    w.contentView?.addSubview(card)
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    let rows = { v.visibleText.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) }
    #expect(try await waitFor(15) { rows().contains("300") })
    var total = -1
    v.onSearch = { if case .total(let count) = $0 { total = count } }
    v.perform(action: "search:150")
    #expect(try await waitFor(5) { total == 1 })
    v.stepSearch(forward: forward, clearOf: card)
    #expect(try await waitFor(5) { (rows().firstIndex(of: "150") ?? 0) > 0 })
    let row = Double(ghostty_surface_size(surface).cell_height_px) / (w.backingScaleFactor)
    let top = GhosttyTerminalView.padY + Double(try #require(rows().firstIndex(of: "150"))) * row
    #expect(top >= 52)   // clear of the card
    #expect(top < 52 + 3 * row)   // and a few rows below it, not further
}
