import Agents
import Core
import Foundation
import os

/// What an agent writes, read off its screen as it is drawn (`DrawnWords`), for who watches its chat and for the
/// messages that are never finished (`StoppedWords`).
final class SaidOnScreen: Sendable {
    /// One turn's screen, with `read` bytes of what was drawn in the turn on it, and the words read off it.
    private struct Kept {
        var turn: Date?, read = 0
        var screen: Screen.Terminal?, words: DrawnWords?
    }
    private let kept = OSAllocatedUnfairLock(uncheckedState: Kept())

    /// What these agents draw last in each frame. A screen amid one is half drawn. Hermes, which prints its lines and
    /// draws its field under them, shows its cursor there again.
    private static func frameEnd(_ agent: String) -> Data {
        Data("\u{1B}[?\(agent == "hermes" ? "25h" : "2026l")".utf8)
    }
    /// The words are read each time this much was drawn, when much was since the last look: fewer than fill a screen.
    private static let step = 16 << 10

    /// The messages the agent wrote in this turn or, once it is over, in the last one, oldest first.
    func texts(of live: LiveSession) throws -> [String] {
        try kept.withLockUnchecked { kept in
            guard let turn = live.turnStarted else {
                kept.screen = nil   // the next turn has one of its own
                return kept.words?.texts ?? []
            }
            if turn != kept.turn { kept = Kept(turn: turn) }
            guard let size = live.pty.size else { return kept.words?.texts ?? [] }   // it died
            let read = kept.screen == nil ? nil : kept.read
            let (bytes, drawn, agent, goesOn) = live.state.withLock { st in
                // Fewer than were read: the next turn began just now.
                let new = read.map { st.turnDrawn - $0 }.flatMap { (0...st.ring.count).contains($0) ? $0 : nil }
                return (
                    new.map { Data(st.ring.suffix($0)) } ?? st.drawn, st.turnDrawn, st.record.agent ?? "", new != nil
                )
            }
            let frameEnd = Self.frameEnd(agent)
            guard let end = bytes.range(of: frameEnd, options: .backwards)?.upperBound else {
                return kept.words?.texts ?? []
            }
            let columns = Int(size.cols)
            var at = 0
            if let screen = kept.screen, goesOn {
                screen.resize(cols: size.cols, rows: size.rows)
            } else {
                // What stood there as the turn began isn't of it.
                let screen = try Screen.Terminal(
                    cols: size.cols, rows: size.rows, styled: true, joins: agent == "hermes")
                let before = min(max(bytes.count - drawn, 0), end)
                at = bytes.range(of: frameEnd, options: .backwards, in: 0..<before)?.upperBound ?? 0
                screen.write(bytes[..<at])
                (kept.screen, kept.words) = (screen, DrawnWords(agent, after: try screen.text(), columns: columns))
            }
            while at < end, let screen = kept.screen {
                let next = bytes.range(of: frameEnd, in: min(at + Self.step, end)..<end)?.upperBound ?? end
                screen.write(bytes[at..<next])
                kept.words?.read(try screen.text(), columns: columns)
                at = next
            }
            kept.read = drawn - (bytes.count - end)
            return kept.words?.texts ?? []
        }
    }

    /// The last of them, asked as the turn ends.
    func last(of live: LiveSession) throws -> String? {
        defer { kept.withLockUnchecked { $0.screen = nil } }
        return try texts(of: live).last
    }
}
