import Agents
import Core
import Foundation

// What a session's output says: its reports, title, paste mode, URLs, a busy port, plan limits, an auto answer.

extension LiveSession.State {
    // What a chunk of output says. Whether a chunk has a sequence at all is checked on its bytes, because
    // String.contains compares Characters, and on a stream of output that took most of the daemon's time.

    /// Reads OSC 7501 reports and ConEmu progress, and returns true when the agent asked whether Kelp reads the
    /// reports. The status of an agent with hooks comes from them, and its reports add what each subagent does and what
    /// no hook says (`besideHooks`).
    mutating func readReports(_ text: String, _ data: Data) -> Bool {
        var probe = false
        if data.range(of: Data(ProgramStatus.prefix.utf8)) != nil || !oscCarry.isEmpty {
            for item in ProgramStatus.scan(text, carry: &oscCarry) {
                switch item {
                case .query: probe = true
                case .report(let report):
                    if report.id == nil, report.state == "idle" { saidItRests = Self.restsAtPrompt.contains(agent.id) }
                    if hooked { besideHooks(report) }
                    if report.id != nil || report.state == "clear" { subagentReported(report) }
                    if report.id == nil, !hooked { apply(report) }
                }
            }
        }
        if data.range(of: Data(ProgramStatus.conEmuPrefix.utf8)) != nil,
            let progress = ProgramStatus.conEmuProgress(text).last
        {
            record.progress = progress
        }
        return probe
    }

    /// What a chunk may change on the row beside its status.
    var rowSays: (String, Int?, LimitHit?, UUID?, [String: String]?) {
        (record.summary, record.progress, record.limitHit, record.codexThread, record.subagents)
    }

    /// Notes what Claude Code or Codex reports of its turn. Both say "done" or "error" when one ends by itself, and
    /// only "idle" when a stop or a "No" cut it short, so that needs no look at the screen, which shows the words of an
    /// older stop again. OpenCode says "idle" after every turn. Where Codex's hooks said otherwise, its files are asked
    /// (`followReport`).
    mutating func turnReported(_ state: String) {
        guard [Session.claudeAgent, Session.codexAgent].contains(record.agent) else { return }
        switch state {
        case "working": kept.ownTurn = .runs
        case "done", "error": kept.ownTurn = .over
        case "idle" where kept.ownTurn == .runs: kept.ownTurn = .cut
        case "idle" where kept.ownTurn == nil: kept.ownTurn = .over   // at its first prompt
        default: break
        }
        // A turn toward a goal begins with no prompt, though maybe with a tool's hook.
        turnToldAt = missesTurn || record.agent == Session.codexAgent && kept.ownTurn == .runs ? Date() : nil
    }

    /// Whether Codex reports that it works while the row rests, or that it rests while the row works.
    var missesTurn: Bool {
        guard let turn = kept.ownTurn, record.agent == Session.codexAgent, record.tmux == nil, detector.hooked else {
            return false
        }
        return turn == .runs
            ? [.idle, .done, .error].contains(detector.status) : detector.status == .working && !kept.holding
    }

    /// The answers to what a chunk asks its terminal (`TerminalReplies.answers`). Nothing while one is attached, which
    /// answers by itself.
    func answers(to chunk: Data) -> Data {
        func keyboard() -> Int {
            var modes = ringModes
            modes.read(ring)
            return modes.keyboardFlags
        }
        return attached.isEmpty
            ? TerminalReplies.answers(to: chunk, keyboard: keyboard(), agent: record.isAgent) : Data()
    }

    /// A desktop notification from a program in a terminal or a command (OSC 9, 777 or 99) is its news: a done report
    /// with the notification's text as its line, so the rules for a program's reports apply. One in 10 s at most, so
    /// a chatty program can't ring on. An agent's own aren't read: its hooks or reports say more. Returns whether it
    /// told.
    @discardableResult
    mutating func readNotifications(_ text: String, _ data: Data, at now: Date = Date()) -> Bool {
        guard !record.isAgent,
            data.range(of: Data("\u{1B}]9".utf8)) != nil || data.range(of: Data("\u{1B}]777;".utf8)) != nil
                || !notifyCarry.isEmpty
        else { return false }
        var told = false
        for line in ProgramStatus.notifications(text, carry: &notifyCarry, parts: &notifyParts)
        where now >= notifiedAt + 10 {
            notifiedAt = now
            apply(.init(state: "done", msg: line))
            record.unread = true   // news again, even when it was done before
            told = true
        }
        return told
    }

    /// Reads the shell's OSC 133 marks. Kelp's own (tagged `marksTag`) say which command runs, in which folder, and
    /// how it ended (`ShellCommand`); any prompt ends what a program there said of its work (OSC 7501's working and
    /// blocked, a progress bar), as the program is gone. Returns whether the record changed.
    @discardableResult
    mutating func readMarks(_ text: String, _ data: Data, at now: Date = Date()) -> Bool {
        guard data.range(of: Data(ShellMarks.prefix.utf8)) != nil || !marksCarry.isEmpty else { return false }
        let before = (
            record.shellCommand, record.lineSent, record.unread, record.progress, record.subagents, record.title
        )
        for (mark, aid) in ShellMarks.scan(text, carry: &marksCarry) {
            let kelp = aid != nil && aid == marksTag
            switch mark {
            case .prompt:
                promptBack()
                if kelp { shellFolder = PTY.folder(of: record.pid) }
                // Only the prompt after a command: one drawn before the line arrived may be read after it was sent.
                if kelp, ranSinceLine { record.lineSent = nil }
            case .input where kelp:
                promptReady = true
            case .command(let line, let dir) where kelp && record.isTerminal:
                ranSinceLine = true
                record.shellCommand = ShellCommand(line: line ?? "", started: now, dir: dir)
                if let again = againTyped, line == again.line { ranAgain(again.command, at: now) }
                record.unread = false   // the last command's result is over
                commandDue = now + ShellCommand.long
            case .ended(let exit) where kelp:
                ranSinceLine = true
                guard var command = record.shellCommand, command.ended == nil else { continue }
                command.ended = now
                command.exit = exit
                record.shellCommand = command
                commandDue = nil
                if command.mark != nil { record.unread = true }   // news until it's looked at
            default: break
            }
        }
        nameAfterShell(at: now)
        return before != (
            record.shellCommand, record.lineSent, record.unread, record.progress, record.subagents, record.title
        )
    }

    /// A line went to a terminal's shell (`Session.lineSent`), typed or sent: pending until the prompt after a command
    /// the shell starts or ends from now. Returns whether that changed the record.
    /// Limit: a line that runs no command (empty, a syntax error) stays pending until the next command's prompt.
    @discardableResult
    mutating func sentLine() -> Bool {
        guard record.isTerminal else { return false }
        ranSinceLine = false
        guard record.lineSent != true else { return false }
        record.lineSent = true
        return true
    }

    /// Notes that the user wrote in the chat (`Session.userWrote`). Returns whether that changed the record.
    mutating func userWrote() -> Bool {
        guard record.userWrote != true else { return false }
        record.userWrote = true
        return true
    }

    /// Names a terminal after what runs in it (`shellName`), unless it was named by hand. Returns whether that changed
    /// its name.
    @discardableResult
    mutating func nameAfterShell(at now: Date = Date()) -> Bool {
        guard record.isTerminal, !record.titleManual, let name = shellName(at: now), name != record.title else {
            return false
        }
        record.title = name
        return true
    }

    /// What a terminal's shell says runs in it: the command as typed once it has run a second (a shorter one would
    /// only blink), and while its done or failed mark shows; else the folder the shell waits in, `~` at home. nil until
    /// the shell's first prompt, and for a shell without Kelp's marks.
    func shellName(at now: Date) -> String? {
        if let command = record.shellCommand, let line = command.line.split(whereSeparator: \.isNewline).first,
            command.mark != nil || (command.ended == nil && now >= command.started + 1)
        {
            return line.trimmingCharacters(in: .whitespaces)
        }
        return shellFolder.map { $0 == NSHomeDirectory() ? "~" : ($0 as NSString).lastPathComponent }
    }

    /// Run Again's line started the program: it is recorded as the program's own arguments, as the bar shows them, and
    /// they stay its way back (a new one it says replaces them), so running it again never reads them as shell text.
    private mutating func ranAgain(_ command: ResumeCommand, at now: Date) {
        againTyped = nil
        record.shellCommand?.line = RunAgain.argv(command).shown
        record.resume = command
        record.resume?.at = now
    }

    /// Shows the running command on its tab once it has run `ShellCommand.long` seconds. Returns whether it did.
    mutating func commandRanLong(at now: Date = Date()) -> Bool {
        guard let due = commandDue, now >= due, var command = record.shellCommand, command.ended == nil else {
            return false
        }
        commandDue = nil
        command.long = true
        record.shellCommand = command
        return true
    }

    /// A prompt came back, so the program that reported working or asking there is gone, and so are its subagents.
    private mutating func promptBack() {
        guard !hooked else { return }
        record.progress = nil
        record.reportedBy = nil
        record.subagents = nil
        record.subagentTasks = nil
        if [.working, .waiting].contains(detector.status) {
            detector.override(.idle, because: "a prompt came back (OSC 133)")
        }
    }

    /// A hook knows a subagent's kind and may come first, so a report never overwrites the kind; it adds only what the
    /// report itself knows. Nor does it start one for an agent whose hooks tell of them, because such an agent has
    /// records for other things too: Claude Code for a command in the background, Codex for a dialog at start,
    /// OpenCode for the conversation itself. fx's socket (`herdr`) doesn't tell, so its records do.
    /// A clear takes the records under its id along ("a1/b2" under "a1"), and one with no id takes them all.
    private mutating func subagentReported(_ said: ProgramStatus.Report) {
        // Muse tells the same way of its own turn after a subagent's end, and of each command that runs, a server too.
        if agent.id == "muse", let id = said.id, !id.hasPrefix("agent-") { return }
        var report = said, running = record.subagents ?? [:], tasks = record.subagentTasks ?? [:]
        // Grok says its agent's id without the dashes, under the number of the chat it is of. Its files have the id.
        if let id = said.id?.wholeMatch(of: /s\d+\/(\w{8})(\w{4})(\w{4})(\w{4})(\w{12})/) {
            report.id = [id.1, id.2, id.3, id.4, id.5].joined(separator: "-")
        }
        if let id = report.id, report.state == "working" || report.state == "blocked" {
            if running[id] == nil, !hooked || agent.hooks == .herdr { running[id] = "" }
            if let title = report.title { tasks[id] = title }
        } else {
            let gone = { (id: String) in
                guard let cleared = report.id else { return true }
                return id == cleared || (report.state == "clear" && id.hasPrefix(cleared + "/"))
            }
            running = running.filter { !gone($0.key) }
            tasks = tasks.filter { !gone($0.key) }
        }
        let over = (record.subagents ?? [:]).keys.filter { running[$0] == nil }
        record.subagents = running.isEmpty ? nil : running
        record.subagentTasks = tasks.isEmpty ? nil : tasks
        for id in over { tool("PostToolBatch", agent: id) }   // it asks nothing more
    }

    /// A new topic from the terminal title the agent sets.
    mutating func readTopic(_ text: String, _ data: Data) -> String? {
        guard wantsTopic, data.range(of: Data("\u{1B}]".utf8)) != nil || !titleCarry.isEmpty,
            let topic = TerminalTitle.scan(text, carry: &titleCarry).last.flatMap({
                TerminalTitle.topic($0, names: selfNames, namesChats: agent.transcript == .claude)
            }), topic != lastTopic
        else {
            return nil
        }
        lastTopic = topic
        return topic
    }

    /// Bracketed paste switched on or off (the sequence can be split across reads). oh-my-pi also asks whether it is on
    /// ("?2004$p"), which switches nothing.
    mutating func notePasteMode(_ data: Data) {
        var scan = pasteCarry + data
        pasteCarry = Data(scan.suffix(7))
        while let mode = scan.range(of: Data("\u{1B}[?2004".utf8), options: .backwards) {
            let set = scan[mode.upperBound...].first
            if set == UInt8(ascii: "h") || set == UInt8(ascii: "l") {
                kept.pasteMode = set == UInt8(ascii: "h")
                return
            }
            scan = scan[..<mode.lowerBound]
        }
    }

    /// The keys that answer a question the manifest knows (a menu is steered instead, see `steer`).
    mutating func autoAnswer() -> (input: String, asked: NSRegularExpression, after: Double)? {
        guard !autoAnswers.isEmpty, !typedYet, Date().timeIntervalSince(started) < 90 else { return nil }
        let tail = screen(4000)
        let whole = NSRange(tail.startIndex..., in: tail)
        guard let index = autoAnswers.firstIndex(where: { $0.0.firstMatch(in: tail, range: whole) != nil }) else {
            return nil
        }
        let answer = autoAnswers[index].1
        if let choose = answer.choose,
            let re = Log.session.attempt(
                "an auto-answer's choice pattern", { try NSRegularExpression(pattern: choose) })
        {
            steering = (re, Date(), .distantPast, autoAnswers[index].0, nil)
            autoAnswers.remove(at: index)   // closed loop, see steer()
            return nil
        }
        let asked = autoAnswers.remove(at: index).0
        dialogSettled = true
        answersDue += 1
        return (answer.input, asked, answer.after ?? 0.4)
    }

    /// The first local URL the session prints (a dev server's), with 0.0.0.0 and [::] read as localhost.
    mutating func localURL(_ plain: String) -> String? {
        guard !sawURL, wantsURL, let url = LocalURL.first(in: plain) else { return nil }
        sawURL = true
        return url
    }

    /// The port a server couldn't get, once. A run that already printed its page's URL got a port.
    mutating func busyPort(_ plain: String) -> Int? {
        guard !sawURL, !sawBusy, wantsURL else { return nil }
        guard
            let match = LiveSession.busyRegex.firstMatch(in: plain, range: NSRange(plain.startIndex..., in: plain))
        else { return nil }
        let range = [1, 2].lazy.compactMap { Range(match.range(at: $0), in: plain) }.first
        sawBusy = true
        return range.flatMap { Int(plain[$0]) }
    }

    /// The plan limits the session's agent printed, when they changed (`limitScreen`: Claude Code's usage screen, or
    /// the screen Cursor Agent or Codex prints once it ran out).
    mutating func newLimits(_ data: Data) -> [LimitScreens.Reading] {
        guard let limitScreen, data.range(of: Data("limit".utf8)) != nil else { return [] }
        let found = LimitScreens.read(limitScreen, screen(1200))
        if !hooked || limitScreen == .codex, let hit = found.first(where: { $0.percent >= 100 }) {
            limitSeen = (LimitHit(kind: hit.kind, resets: hit.resets), Date())
            settleLimit()
        }
        guard !found.isEmpty, found != lastLimits else { return [] }
        lastLimits = found
        return found
    }

    /// Plan-limit words count only when a turn stopped near them; the same words in a file the agent reads, or in a
    /// test's output, stop nothing. Claude Code's hooks report a limit themselves (`hitLimit`). Codex's don't, but it
    /// reports that its turn failed.
    /// Limit: words printed in the last half minute of a turn that ended for another reason count too.
    mutating func settleLimit() {
        guard let seen = limitSeen, record.status == .error || record.status == .done && !hooked,
            let at = record.statusAt, abs(seen.at.timeIntervalSince(at)) < 30
        else { return }
        record.limitHit = seen.hit
        limitSeen = nil
    }

    /// A sign of life from the agent: a hook, or what it printed.
    mutating func heard(at now: Date = Date()) {
        lastHookAt = now
        lastLifeUp = ProcessInfo.processInfo.systemUptime
    }
}
