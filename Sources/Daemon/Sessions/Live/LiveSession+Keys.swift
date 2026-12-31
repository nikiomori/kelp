import Agents
import Core
import Foundation

// The user's keys: what a press means (a stop, a menu's answer, y/n) and what typing does to the session.

extension LiveSession {
    /// Esc or ⌃C, as one byte or as the kitty keyboard protocol sends them once the agent turns the protocol on (Claude
    /// Code does): ESC[27u and ESC[99;5u. On a non-Latin layout the layout's own letter comes first (ESC[1089::99;5u).
    static func isStopKey(_ keys: Data) -> Bool {
        keys == Data([0x1B]) || keys.contains(0x03)
            || (keys.first == 0x1B
                && String(decoding: keys, as: UTF8.self).wholeMatch(of: TerminalReplies.kittyStop.regex) != nil)
    }

    /// Keys that pick an option in an agent's menu: Return, a digit, ⇧Tab (Claude Code's "allow all edits during this session").
    static func answersMenu(_ keys: Data) -> Bool {
        let text = String(decoding: keys, as: UTF8.self)
        if keys.contains(0x0D) || (keys.count == 1 && (0x31...0x39).contains(keys[0])) || text == "\u{1B}[Z" {
            return true
        }
        return kittyKey(text).map { $0 == (13, 0) || $0 == (9, 1) } ?? false
    }

    /// Whether the keys have a Return, as a byte or as the kitty keyboard protocol sends it.
    static func sendsLine(_ keys: Data) -> Bool {
        keys.contains(0x0D) || kittyKey(String(decoding: keys, as: UTF8.self)).map { $0 == (13, 0) } == true
    }

    /// Keys that move a menu's cursor without picking: arrows, Tab, ⇧Tab.
    static func movesInMenu(_ keys: Data) -> Bool {
        (keys.first == 0x1B || keys.first == 0x09)
            && String(decoding: keys, as: UTF8.self).wholeMatch(of: TerminalReplies.menuMoves.regex) != nil
    }

    /// The one key some agents take for an answer (Codex's y, a, n).
    static func saysYesOrNo(_ keys: Data) -> Bool { keys.count == 1 && "yanYAN".utf8.contains(keys[0]) }

    /// Decodes a key press as the kitty keyboard protocol sends it (ESC[key:shifted:base;mods:event u). It returns the
    /// key on the Latin layout (`base`, when a non-Latin layout is on) and the modifiers (⇧ 1, ⌥ 2, ⌃ 4; lock keys are
    /// left out), or nil for a key release.
    static func kittyKey(_ sequence: String) -> (key: Int, mods: Int)? {
        guard sequence.hasPrefix("\u{1B}["), let match = sequence.wholeMatch(of: TerminalReplies.kittyPress.regex),
            match.4.map({ $0 != "3" }) ?? true, let key = Int(match.2 ?? match.1)
        else { return nil }
        return (key, ((match.3.flatMap { Int($0) } ?? 1) - 1) & 0b111111)
    }

    /// Keystrokes from a UI: the first submitted line becomes the source of the tab title. `byUser` says that they are
    /// the user's, not an agent's.
    func userInput(_ keys: Data, byUser: Bool = true) {
        guard !state.withLock({ $0.letGo }) else { return }   // its program stopping or handed over: an attach's keys go nowhere
        let reply = TerminalReplies.isReply(keys)   // the terminal answering the agent, not the user typing
        let pointer = reply ? nil : TerminalReplies.pointer(keys)
        let answer = answer(by: keys)   // before the key changes the screen
        state.withLock { st in   // under the lock: keys held for the first prompt go before these
            if !reply, pointer != .passing { st.approval = nil }
            let send = reply ? keys : st.keysToSend(keys)
            if !send.isEmpty { write(send) }
        }
        guard !reply else { return }
        // The mouse over an agent that follows it isn't typing either: it counted as text in the box, so a child's
        // report was never typed, and as a look at a draft nobody had read.
        guard pointer != .passing else { return }
        let firstPrompt = state.withLock { st -> String? in
            // Keys that answer a question or menu on screen ("1", Return on an option) aren't a line being written.
            let ofPlan = st.asksOfGroksPlan
            let answering =
                ofPlan || st.trustQuestionOpen() || st.menuOpen()
                || (st.waits && keys.count == 1 && (0x31...0x39).contains(keys[0]))
            st.typedYet = true
            st.noteAnswer(answer)
            (st.lastInputAt, st.dialog.way) = (Date(), nil)
            // Moving through "trust this folder?" doesn't answer it: a launch prompt typed then would land its Enter on
            // whichever option the cursor reached ("No, exit"), and its text would be lost.
            if !(st.trustQuestionOpen() && Self.movesInMenu(keys)) { st.dialogSettled = true }
            let stops = Self.isStopKey(keys) && st.record.status == .working
            if pointer == nil, !stops { st.kept.draftWaiting = false }
            st.detector.input(typing: !keys.contains(0x0D))   // keys without Return: the prompt is still being written
            var read: Session?
            if st.record.unread {
                st.record.unread = false
                read = st.record
            }   // typing into a session counts as reading it
            let sent = keys.contains(0x0D) && st.sentLine()
            let wrote = byUser && !answering && Self.sendsLine(keys) && st.userWrote()
            if sent || wrote { read = st.record }
            if keys.contains(0x0D), !answering { st.kept.turnRights.userSent() }
            if st.record.passwordPrompt == true, keys.contains(0x0D) || keys.contains(0x0A) {
                st.record.passwordPrompt = nil   // the line is sent: the lock goes before the program reads it
                read = st.record
            }
            // Hooks send nothing for a cut-short turn, and a heuristic would call it done a few seconds late, so the
            // screen decides.
            if stops || Self.isStopKey(keys) && st.saysItself && st.record.status == .waiting {
                st.interruptArmed = (Date(), "")
                st.stopKeyAt = Date()
                st.kept.unheard = []   // the user takes back what the turn is about
            }
            if stops, !st.tuning, st.agent.givesBack != nil { noteGivenBack() }
            if st.saysItself {
                // An answer to a question or a permission menu means the agent works again (Claude Code sends no hook
                // for that).
                if st.waits && !st.isUsers || st.asked,
                    Self.answersMenu(keys) || st.menuFollows && st.dialog.takes(keys)
                {
                    st.interruptArmed = (Date(), "")
                    if st.answeredOne() { st.detector.override(.working, because: "an answer typed in the terminal") }
                }
            } else if st.waits, !st.asked, !ofPlan,   // one a hook told has its end told too
                !(st.isAway && st.detector.reported),
                // So has Crush's, whose form stays open at Esc, or its screen ends it, as it does what the user opened.
                st.record.agent != "crush", !st.isUsers,
                Self.answersMenu(keys) || Self.isStopKey(keys) || Self.saysYesOrNo(keys)
            {
                st.detector.answered()
            }
            emit(st.sync() ?? read)
            if pointer != nil { return nil }
            if answering {
                st.kept.typing = ""
                return nil
            }
            // What answers (Crush's "a"), moves in the chat or goes into a dialog isn't in the field: its line stays as
            // it is.
            return st.isAway || st.dialog.before != nil ? nil : st.noteTyping(keys)
        }
        if let line = firstPrompt {
            let cb = callbacks.firstPrompt
            DispatchQueue.global().async { cb(line) }
        }
    }
}

// MARK: - The chat's name

extension LiveSession {
    /// Names the chat by `message`, sent to it from outside its terminal, when that is the first one.
    func named(by message: String) {
        guard let first = state.withLock({ $0.firstPrompt(SentPictures(message).words) }) else { return }
        let name = callbacks.firstPrompt
        DispatchQueue.global().async { name(first) }   // it runs git
    }
}

extension LiveSession.State {
    /// `line` when it is the first of 8 characters or more, once.
    mutating func firstPrompt(_ line: String) -> String? {
        guard !sawFirstPrompt, line.count >= 8, !Self.isCommand(line) else { return nil }
        sawFirstPrompt = true
        return line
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
            sent(line, isTyped: true)
        }
        return firstPrompt(line)
    }

    private mutating func dropWord() {
        while kept.typing.last == " " { kept.typing.removeLast() }
        while let last = kept.typing.last, last != " " { kept.typing.removeLast() }
    }
}
