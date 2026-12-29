import Agents
import Core
import Foundation
import GitKit
import os

extension LiveSession {
    /// Everything about the session that changes, only ever read or written inside `state.withLock`. The `let`s are
    /// fixed while one program is in front (`turned`).
    struct State {
        var record: Session
        var detector: StatusDetector
        let hooked: Bool   // agents with hooks report their state themselves; others may through OSC 7501
        let agent: AgentManifest   // how its argv names the conversation it continues (`following`)
        let selfNames: [String]   // what a title that only names the program or its folder contains (TerminalTitle.topic)
        let trail: StatusTrail
        let started = Date()
        let wantsTopic: Bool, wantsURL: Bool
        let limitScreen: AgentManifest.LimitScreen?   // what it prints of its plan's limits, read as it runs

        // Output: the last `ringLimit` bytes, the modes in effect where they start (the bytes the ring dropped had set
        // them), and the log.
        var ring = Data(), ringModes = TerminalModes()
        var logSize: Int
        var attached = Set<Int>()   // connection ids receiving raw output
        var lastOutputAt: Date?
        var lastInputAt: Date?   // keys from a UI, not the terminal's replies
        /// TUIs redraw everything after a resize; that output isn't the agent working.
        var redrawUntil = Date.distantPast
        var size: (cols: UInt16, rows: UInt16)?   // the terminal's, from its start on
        /// The size a redraw gives back once the program has read the row it took (`redraw`).
        var redrawBack: (cols: UInt16, rows: UInt16)?
        var kept = Kept()   // what goes over an update
        var final = false   // deleted, or its last record saved: nothing it does may save its record again
        var letGo = false   // out of `live`, its program stopping: no new attach (`letGo()`)
        var inputs = 0, inputsInFlight = 0   // client input taken (`input`)
        var ended = false
        var onTrial = false   // opened anew with a change, till it's up: its end by itself is no news (`ChatReopening`)

        // What the output says.
        var oscCarry = "", titleCarry = "", marksCarry = "", resumeCarry = "", lastTopic: String?, runsWith: ChatSetup?
        /// A terminal's own tag on its shell's marks (`ShellMarks.tagVariable`) and its token for programs' ways back
        /// (`ProgramResume`); nil for any other session.
        var marksTag: String?, resumeToken: String?
        /// The time of the last way back taken from each program (`readResume`).
        var resumeTimes: [Int32: Int] = [:]
        /// The line Run Again typed for a program's way back, and that way back: the command it starts is the program.
        var againTyped: (line: String, command: ResumeCommand)?
        /// A desktop notification cut off at the end of a read, and when the last one was told (`readNotifications`).
        var notifyCarry = "", notifiedAt = Date.distantPast
        /// kitty's notifications sent in parts, until their last one (`ProgramStatus.notifications`).
        var notifyParts: ProgramStatus.NotificationParts = [:]
        /// When the shell's running command has run `ShellCommand.long` seconds and shows on its tab; nil once it does,
        /// or ended (`commandRanLong`).
        var commandDue: Date?
        /// The folder the shell was in at its last prompt (Kelp's marks), which names the terminal while it waits.
        var shellFolder: String?
        var utf8Carry = Data()   // the start of a character the last chunk was cut in (`UTF8Chunks`)
        var pasteCarry = Data()
        var sawURL = false, sawBusy = false, lastLimits: [LimitScreens.Reading] = []
        /// An agent without hooks printed that its plan ran out. It counts if the turn then stops (`settleLimit`).
        var limitSeen: (hit: LimitHit, at: Date)?
        /// Turns in a row an API error that passes ended and Kelp went on with (`LiveSession.retry`).
        var retries = 0
        var lastHookAt = Date.distantPast, compactManual = false
        /// What the row said before a compaction wrote on it.
        var compactSummary: String?
        /// The last output or hook on the clock that stands still while the Mac sleeps (`releaseStale`).
        var lastLifeUp = ProcessInfo.processInfo.systemUptime
        /// When the latest hook heard ran (`SessionHook.at`), the latest that told of no permission dialog, and those
        /// that did since (`newest`).
        var newestHook: TimeInterval = 0, newestSaid: TimeInterval = 0, askedAt: Set<TimeInterval> = []
        /// When a line went into an agent whose hooks haven't spoken yet, so a hook should come now (`hooksSilent`).
        var lineSentUp: TimeInterval?
        /// What its shell tool ran (`ran`), the last `commandLimit`; `commandChanges` counts the changes, for the watchers.
        /// Limit: in memory, so a restarted background service starts the list over; the transcript keeps them all.
        var commands: [AgentCommand] = [], commandChanges = 0
        /// The subagent of each kept command, by tool call id, when its hook said (`browsing`).
        var commandAgents: [String: String] = [:]
        /// The files of the Reads in a row the row's step counts (`took`).
        var readFiles: Set<String> = []
        /// The file its tools changed last, and how many edits so far (`edits` watchers).
        var lastEdit: String?, edits = 0
        var saying: [Saying] = []   // the messages shown since the prompt (`said`)
        var told: (conversation: String?, lines: Set<String>)?   // the given pages it knows of (`untold`)
        /// Set by Esc, ⌃C or an answer while the agent works or asks. No hook says that a turn was cut short: Claude
        /// Code's own last report does (`claudeRests`), and others' screens ("Interrupted…"), of which `seen` is new.
        var interruptArmed: (at: Date, seen: String)?, claudeRests: Bool?
        /// The questions Kelp asks (`LiveSession.askForKelp`), oldest first. The row asks the oldest, whatever the
        /// screen and the hooks say, until they're over.
        var kelpQuestions: [(text: String, id: UUID)] = []
        var kelpQuestion: String? { kelpQuestions.first?.text }
        var askedWords: String?   // the agent's own question, as the row says it (`wordQuestion`)
        /// Rotates when a terminal permission is reported, including a repeat of the same question.
        var menuID = UUID() { didSet { permissionHookAt = nil } }
        var permissionHookAt: TimeInterval?
        var approval: ApprovalSource?
        /// The /goal set by the prompt that started this turn: its first Stop comes before a check is written.
        var goalAsked: String?
        /// When Esc or ⌃C was pressed while the agent worked. An idle it reports in the seconds after is that stop, not
        /// a finished turn.
        var stopKeyAt = Date.distantPast
        // Typing into it (LiveSessionInput).
        var autoAnswers: [(NSRegularExpression, AgentManifest.AutoAnswer)]
        /// Auto-answers whose key isn't pressed yet: text typed now would go into their question (`readyForText`).
        var answersDue = 0
        /// Whether the program has drawn and gone quiet once (or 25 s passed). Text typed before then could land in a
        /// program still starting.
        var startedUp = false
        /// When the program drew its first screen, and whether it said that it rests at its prompt (`settled`).
        var drewAt: Date?, saidItRests = false
        /// Text waiting until the program is ready (drawn, quiet, no question open), first in first out: the launch
        /// prompt, then whatever was sent while it waited.
        var pendingPrompts: [(text: String, draft: Bool, paste: Bool)] = []
        /// Whether the shell started or ended a command since the last line was sent (`Session.lineSent`).
        var ranSinceLine = false
        /// Keys typed into a new terminal before its shell's first prompt, waiting for it (`keysToSend`); nil when
        /// nothing waits for a prompt.
        var heldKeys: Data?
        /// The shell's first prompt takes input: Kelp's own mark of where typing starts came.
        var promptReady = false
        var reports: [String] = []   // what its children said, for when it rests (`takesReport`)
        /// Someone answered the agent's first question (the user typed, or Kelp's auto-answer pressed its key). From
        /// then on, a trust dialog's words left in the scrollback no longer hold the launch prompt back.
        var dialogSettled = false
        /// Whether anything was typed into the session yet, by the user or by Kelp (a prompt). Startup answers are only
        /// for what the agent asks before that; after it, a matching line is something the agent read or wrote, not its
        /// own dialog.
        var typedYet = false
        /// Kelp has one of the agent's own screens open to change what the chat runs with (`tune`), looks at its field
        /// after a stop (`stop`), or takes the chat back (`ChatReopening.goBack`), so nothing else is typed.
        var tuning = false, dialog = Dialog(), seen = SeenRunning(), shown = ShownState()
        /// A menu answer in progress: it moves one step at a time, re-reading the screen, and presses Enter only on the
        /// wanted option. `screen` is what must still be on screen for each key (the dialog being answered); it is nil
        /// for a menu the user answers from a notification.
        var steering:
            (choose: NSRegularExpression, since: Date, lastKey: Date, screen: NSRegularExpression?, questionId: UUID?)?
        /// The version an update last restarted it for (`restartAgent`).
        var updatedTo: String?
        var sawFirstPrompt = false

        // Turns: written by turnWork, read by requests.
        var turnTree: String?, turnFolder: String?, turnResult: Turn?, turnStart: Date?, turnDrawn = 0, inTurn = false
        /// The turn kept in the store (`SessionTurns.Mark.id`), how it left the folder, how many left `StoppedWords`.
        var turnMark: String?, turnEndTree: String?, stoppedWords = 0
        /// What the user sent to start this turn: a message queued during it doesn't name it.
        var turnPrompt = ""
        /// The last line sent (a prompt): what a turn that starts is named after in its history.
        var lastSent = "", lastSentAt = Date.distantPast
        /// What was sent while this turn ran (marks sent with Send Now): at its end, the pages they were about hand
        /// their marks back as the turn's own prompt's do.
        var turnSent: [String] = []

        /// A line sent with Return.
        mutating func sent(_ text: String) {
            (lastSent, lastSentAt) = (text, Date())
            if inTurn { turnSent.append(text) }
        }

        init(record: Session, manifest: AgentManifest, logSize: Int, callbacks: Callbacks, trail: StatusTrail) {
            self.record = record
            self.trail = trail
            detector = StatusDetector(manifest: manifest)
            if record.status == .done { detector.override(.done, because: "it was before its agent started again") }
            hooked = manifest.hooks != nil
            agent = manifest
            selfNames = [manifest.id, manifest.name, (record.cwd as NSString).lastPathComponent]
            autoAnswers = manifest.autoAnswers.compactMap { answer in
                Log.session.attempt("\(manifest.id)'s auto-answer pattern") {
                    try NSRegularExpression(pattern: answer.pattern)
                }.map { ($0, answer) }
            }
            self.logSize = logSize
            (wantsTopic, wantsURL) = (callbacks.topic != nil && record.isAgent, callbacks.localURL != nil)
            limitScreen = manifest.limitScreen
            // A command still running in a terminal taken over from the kelpd an update replaced.
            commandDue = record.shellCommand.flatMap {
                $0.ended == nil && $0.long != true ? $0.started + ShellCommand.long : nil
            }
            dialogOver()
        }

        /// The last `bytes` of what it printed, without escapes: what's on screen, near enough.
        func screen(_ bytes: Int) -> String {
            StatusDetector.stripANSI(String(decoding: ring.suffix(bytes), as: UTF8.self))
        }

        /// The modes in effect where the history (the ring's last `ringLimit` bytes) starts.
        var historyModes: TerminalModes {
            var modes = ringModes
            modes.read(ring.dropLast(LiveSession.ringLimit))
            return modes
        }

        /// Whether this status starts its turn or ends it. A dialog is part of the turn: what it did before the question counts
        /// too, and the answer doesn't start another.
        mutating func turnMoved(to status: AgentStatus) -> (starting: Bool, ending: Bool) {
            let starting = status == .working && !inTurn, ending = inTurn && status != .working && status != .waiting
            if starting {
                inTurn = true
                turnSent = []
                (turnStart, turnDrawn) = (Date(), 0)
                turnFolder = record.currentDir
                turnEndTree = nil
            }
            if ending { inTurn = false }
            return (starting, ending)
        }

        /// Releases a row that says working or asks while the screen stood still for minutes and no hook came. A Stop
        /// (or a compaction's end) Kelp doesn't know of or missed would leave it working, keeping the Mac awake, until
        /// the next prompt, and a turn cut short elsewhere (Remote Control, a No there) sends no hook at all and only
        /// prints that it was. Claude Code redraws its timer every second while it works, but a session held for what
        /// it waits for is quiet by design.
        /// A menu on that screen is a question whose hook never came, so it waits for the user, and its turn goes on
        /// after.
        /// Limit: a still screen is the only evidence, and the answer, done, is also what a quiet but live agent would
        /// get.
        mutating func releaseStale(at up: TimeInterval = ProcessInfo.processInfo.systemUptime) {
            let limit: TimeInterval = kept.holding || record.subagents != nil ? 1800 : 180
            let status = detector.status
            guard saysItself, status == .working || status == .waiting, up - lastLifeUp > limit else { return }
            lastLifeUp = up   // looked at; the next look comes as long after
            if menuOpen() {
                if status == .working {
                    detector.override(.waiting, because: "no sign of life for \(Int(limit)) s, and a menu on screen")
                }
                return
            }
            if LiveSession.printedStopped(screen(1500)) {
                nothingAsked()
                release()
                detector.override(
                    .idle, because: "no sign of life for \(Int(limit)) s, and it says its turn was cut short")
                return
            }
            guard status == .working else { return }
            release()
            detector.override(.done, because: "no sign of life for \(Int(limit)) s")
        }

        /// Drops what the session was held for, which no longer counts.
        private mutating func release() {
            kept.holding = false
            (record.goal, record.awaiting) = (nil, nil)
        }

        /// Whether a tick has nothing to do (`LiveSession.tick`): no status a quiet screen or a silent hook moves on
        /// (working, waiting), nothing timed (the start-up wait, text or a report to type, a menu being walked, an
        /// interrupt watched, a continue, hooks awaited, a quiet working row, a message just sent), and nothing the
        /// record hasn't been told.
        var atRest: Bool {
            startedUp && pendingPrompts.isEmpty && reports.isEmpty && steering == nil && !dialogAwaited
                && (!showsState || logSize == shown.read)
                && interruptArmed == nil && lineSentUp == nil && record.continueAt == nil && record.quietSince == nil
                && kelpQuestions.isEmpty && commandDue == nil && (record.next == nil || !turnEnded) && !answerCame
                && kept.asking.isEmpty && heldKeys == nil && detector.status != .working && detector.status != .waiting
                && (detector.status == record.status || record.status == .exited) && dialog.entered == nil
        }

        /// Copies the detector's status into the record and returns the record when it changed. Ended is final, so a
        /// hook or a keystroke that arrives after the exit doesn't bring the session back.
        mutating func sync() -> Session? {
            record.subagentsAsk(kept.asking.keys)
            let status = kelpQuestion == nil || detector.status == .exited ? detector.status : .waiting
            var said = wordQuestion() || shown.unsettled != nil   // the callback settles it (`SubagentWatch`)
            // A status read off the screen is a guess and is marked as one (`Session.guessed`); hooks and the program's
            // own reports aren't. So is one from `releaseStale` ("no sign of life"), because a still screen is all it
            // had, whatever the agent reported before. It follows the source even when the status stays: a hook that
            // says "working" again ends the guess, and a hooked row read off the screen becomes one.
            let src = detector.source, wasGuess = record.guessed == true
            let guessed = ["screen", "no hook", "no sign of life"].contains(where: src.hasPrefix) ? true : nil
            if record.status != .exited, guessed != record.guessed {
                record.guessed = guessed
                said = true
            }
            guard status != record.status, record.status != .exited, !defers(status) else { return said ? record : nil }
            trail.add("\(record.status.rawValue) → \(status.rawValue)  \(detector.source)")
            if status == .waiting { menuID = UUID() } else { approval = nil }
            record.status = status
            if status != .working {
                record.answered = nil
                compactionOver()
            } else if kept.holding, record.goal == nil {   // a subagent's question is answered
                record.answered = true
            }
            // A plan with every step done goes with its turn; one left unfinished stays for the next.
            if status != .working, status != .waiting, record.plan?.finished == true { record.plan = nil }
            if status != .working, status != .waiting { kept.turnRights.ended() }
            if [.done, .idle, .error].contains(status) { heard(guessed: guessed == true, before: wasGuess) }
            if status == .done || status == .waiting || status == .exited || status == .error {
                record.unread = status != .done || kept.verdict?.isQuiet != true   // a run with nothing new is no news
            }
            if status == .done || status == .error {
                settleLimit()
            } else {
                (record.limitHit, record.continueAt) = (nil, nil)   // it moved on
            }
            return record
        }

        /// Notes a session working with no news for 5 minutes. The time of the last news (a hook from an agent that
        /// sends them, else output) is kept in `record.quietSince` until news comes or the session stops working.
        /// Returns whether it changed, for the sidebar.
        mutating func noteQuiet(now: Date = Date()) -> Bool {
            let heard = hooked && kept.hooksSpoke ? lastHookAt : (lastOutputAt ?? .distantPast)
            let last = max(heard, record.statusAt ?? .distantPast)
            let quiet =
                record.status == .working && !record.answeredAtWork && now.timeIntervalSince(last) >= 300 ? last : nil
            guard quiet != record.quietSince else { return false }
            record.quietSince = quiet
            return true
        }

        /// Adds the user's keys to `typing`. Returns the first line of 8 characters or more they send (once), which
        /// names the session.
        mutating func noteTyping(_ data: Data) -> String? {
            let text = String(decoding: data, as: UTF8.self)
            // A stop puts nothing in the box, so it doesn't count as filling it; otherwise a report waiting for an
            // empty box would wait for the next Return. Nor does Crush's Tab, which takes the keys to its chat.
            if !LiveSession.isStopKey(data), record.agent != "crush" || text != "\t" { kept.boxEmpty = false }
            if kept.pasting || text.contains("\u{1B}[200~") || text.contains("\u{1B}[201~") { return notePaste(text) }
            if let kitty = LiveSession.kittyKey(text) {
                switch (kitty.key, kitty.mods) {
                case (13, 0): return sendLine()   // Return (⇧Return is a new line in the box)
                case (99, 4), (117, 4): kept.typing = ""   // ⌃C, ⌃U
                case (119, 4), (127, 2): dropWord()   // ⌃W, ⌥⌫
                default: break
                }
                return nil
            }
            if text == "\u{1B}\u{7F}" {
                dropWord()
                return nil
            }   // ⌥⌫
            if text.hasPrefix("\u{1B}") { return nil }   // arrows, function keys
            var sent: String?
            for ch in text {
                switch ch {
                case "\r", "\n", "\r\n": sent = sendLine() ?? sent
                case "\u{03}", "\u{15}": kept.typing = ""   // ⌃C, ⌃U: the line is dropped
                case "\u{7F}", "\u{08}": if !kept.typing.isEmpty { kept.typing.removeLast() }
                case "\u{17}": dropWord()   // ⌃W
                default:
                    if !ch.isASCII || ch.isLetter || ch.isNumber || ch.isPunctuation || ch.isSymbol || ch == " " {
                        kept.typing.append(ch)
                    }
                }
            }
            return sent
        }

        /// Keys with a paste in them, or in the middle of one: the paste's newlines are text, not Return, and keys
        /// before and after it are typed as usual. A long paste comes in pieces, its end in a later one than its start
        /// (and with what was typed next), so the paste is followed across them; an end without its start is dropped.
        private mutating func notePaste(_ text: String) -> String? {
            let start = "\u{1B}[200~", end = "\u{1B}[201~"
            var rest = Substring(text), sent: String?
            while !rest.isEmpty {
                if kept.pasting {
                    let stop = rest.range(of: end)
                    kept.typing += rest[..<(stop?.lowerBound ?? rest.endIndex)].replacingOccurrences(
                        of: "\r", with: "\n")
                    guard let stop else { break }
                    kept.pasting = false
                    rest = rest[stop.upperBound...]
                } else if let from = rest.range(of: start) {
                    sent = typed(rest[..<from.lowerBound]) ?? sent
                    kept.pasting = true
                    rest = rest[from.upperBound...]
                } else {
                    return typed(rest) ?? sent
                }
            }
            return sent
        }

        private mutating func typed(_ keys: Substring) -> String? {
            let keys = keys.replacingOccurrences(of: "\u{1B}[201~", with: "")
            return keys.isEmpty ? nil : noteTyping(Data(keys.utf8))
        }

        /// Return sends the line. Returns it when it names the chat.
        private mutating func sendLine() -> String? {
            let line = kept.typing.trimmingCharacters(in: .whitespacesAndNewlines)
            (kept.typing, kept.boxEmpty) = ("", true)
            if !line.isEmpty {
                expectHook(after: line)
                sent(line)
            }
            return firstPrompt(line)
        }

        private mutating func dropWord() {
            while kept.typing.last == " " { kept.typing.removeLast() }
            while let last = kept.typing.last, last != " " { kept.typing.removeLast() }
        }
    }
}
