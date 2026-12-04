import Agents
import Core
import Foundation

// What a session's output says: its reports, title, paste mode, URLs, a busy port, plan limits, an auto answer.

extension LiveSession.State {
    // What a chunk of output says. Whether a chunk has a sequence at all is checked on its bytes, because
    // String.contains compares Characters, and on a stream of output that took most of the daemon's time.

    /// Reads OSC 7501 reports and ConEmu progress, and returns true when the agent asked whether Kelp reads the
    /// reports. An agent with hooks is read for its subagents alone, because only there does it say what each does; its
    /// status still comes from its hooks.
    mutating func readReports(_ text: String, _ data: Data) -> Bool {
        var probe = false
        if data.range(of: Data(ProgramStatus.prefix.utf8)) != nil || !oscCarry.isEmpty {
            for item in ProgramStatus.scan(text, carry: &oscCarry) {
                switch item {
                case .query: probe = true
                case .report(let report) where report.id != nil: subagentReported(report)
                case .report(let report) where !hooked: apply(report)
                default: break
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

    /// A desktop notification from a program in a terminal or a command (OSC 9, OSC 777) is its news: a done report
    /// with the notification's text as its line, so the rules for a program's reports apply. One in 10 s at most, so
    /// a chatty program can't ring on. An agent's own aren't read: its hooks or reports say more. Returns whether it
    /// told.
    @discardableResult
    mutating func readNotifications(_ text: String, _ data: Data, at now: Date = Date()) -> Bool {
        guard !record.isAgent,
            data.range(of: Data("\u{1B}]9;".utf8)) != nil || data.range(of: Data("\u{1B}]777;".utf8)) != nil
                || !notifyCarry.isEmpty
        else { return false }
        var told = false
        for line in ProgramStatus.notifications(text, carry: &notifyCarry) where now >= notifiedAt + 10 {
            notifiedAt = now
            apply(.init(state: "done", msg: line))
            record.unread = true   // news again, even when it was done before
            told = true
        }
        return told
    }

    /// Reads the shell's OSC 133 marks. Kelp's own say which command runs and how it ended (`ShellCommand`); any prompt
    /// ends what a program there said of its work (OSC 7501's working and blocked, a progress bar), as the program is
    /// gone. Returns whether the record changed.
    @discardableResult
    mutating func readMarks(_ text: String, _ data: Data, at now: Date = Date()) -> Bool {
        guard data.range(of: Data(ShellMarks.prefix.utf8)) != nil || !marksCarry.isEmpty else { return false }
        let before = (record.shellCommand, record.unread, record.progress, record.subagents)
        for (mark, kelp) in ShellMarks.scan(text, carry: &marksCarry) {
            switch mark {
            case .prompt: promptBack()
            case .command(let line) where kelp:
                record.shellCommand = ShellCommand(line: line ?? "", started: now)
                record.unread = false   // the last command's result is over
                commandDue = now + ShellCommand.long
            case .ended(let exit) where kelp:
                guard var command = record.shellCommand, command.ended == nil else { continue }
                command.ended = now
                command.exit = exit
                record.shellCommand = command
                commandDue = nil
                if command.mark != nil { record.unread = true }   // news until it's looked at
            default: break
            }
        }
        return before != (record.shellCommand, record.unread, record.progress, record.subagents)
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
        record.subagents = nil
        record.subagentTasks = nil
        if [.working, .waiting].contains(detector.status) {
            detector.override(.idle, because: "a prompt came back (OSC 133)")
        }
    }

    /// A hook knows a subagent's kind and may come first, so a report never overwrites the kind; it adds only what the
    /// report itself knows.
    private mutating func subagentReported(_ report: ProgramStatus.Report) {
        guard let id = report.id else { return }
        var running = record.subagents ?? [:], tasks = record.subagentTasks ?? [:]
        if report.state == "working" || report.state == "blocked" {
            if running[id] == nil { running[id] = "" }
            if let title = report.title { tasks[id] = title }
        } else {
            running[id] = nil
            tasks[id] = nil
        }
        record.subagents = running.isEmpty ? nil : running
        record.subagentTasks = tasks.isEmpty ? nil : tasks
    }

    /// A new topic from the terminal title the agent sets.
    mutating func readTopic(_ text: String, _ data: Data) -> String? {
        guard wantsTopic, data.range(of: Data("\u{1B}]".utf8)) != nil || !titleCarry.isEmpty,
            let topic = TerminalTitle.scan(text, carry: &titleCarry).last.flatMap({
                TerminalTitle.topic($0, names: selfNames)
            }), topic != lastTopic
        else {
            return nil
        }
        lastTopic = topic
        return topic
    }

    /// Bracketed paste switched on or off (the sequence can be split across two reads).
    mutating func notePasteMode(_ data: Data) {
        let scan = pasteCarry + data
        if let on = scan.range(of: Data("\u{1B}[?2004".utf8), options: .backwards), on.upperBound < scan.endIndex {
            kept.pasteMode = scan[on.upperBound] == UInt8(ascii: "h")
        }
        pasteCarry = Data(data.suffix(7))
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
        return (answer.input, asked, answer.after ?? 0.4)
    }

    /// The first local URL the session prints (a dev server's), with 0.0.0.0 and [::] read as localhost.
    mutating func localURL(_ plain: String) -> String? {
        guard !sawURL, wantsURL,
            let match = LiveSession.urlRegex.firstMatch(in: plain, range: NSRange(plain.startIndex..., in: plain)),
            let range = Range(match.range, in: plain)
        else { return nil }
        sawURL = true
        return String(plain[range]).replacingOccurrences(of: "0.0.0.0", with: "localhost").replacingOccurrences(
            of: "[::]", with: "localhost")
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
        if !hooked, let hit = found.first(where: { $0.percent >= 100 }) {
            limitSeen = (LimitHit(kind: hit.kind, resets: hit.resets), Date())
            settleLimit()
        }
        guard !found.isEmpty, found != lastLimits else { return [] }
        lastLimits = found
        return found
    }

    /// Plan-limit words count only when a turn stopped near them; the same words in a file the agent reads, or in a
    /// test's output, stop nothing. Hooks report a limit themselves (`hitLimit`).
    /// Limit: words printed in the last half minute of a turn that ended for another reason count too.
    mutating func settleLimit() {
        guard let seen = limitSeen, [.done, .error].contains(record.status), let at = record.statusAt,
            abs(seen.at.timeIntervalSince(at)) < 30
        else { return }
        record.limitHit = seen.hit
        limitSeen = nil
    }
}
