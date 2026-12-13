import Foundation

/// How a web page runs, in four readings that mean the same for every site: how soon it opens, how soon it answers a
/// click, how smoothly it moves, and what it weighs. The card on a page's tab and `kelp browser info` judge them by the
/// limits here, so a person and an agent read the same verdict. A reading is nil until the page gave it.
public struct PageReadings: Equatable, Sendable {
    /// How long the biggest thing on screen took to show (ms), and what it took at this page's load before.
    public var opens: Double?, openedBefore: Double?
    /// The slowest answer to a click or a key since the page opened (ms).
    public var answers: Double?
    /// Frames a second while the page last scrolled or animated.
    public var moves: Double?
    /// The memory of the page's process (bytes), and its CPU now in percent of one core.
    public var memory: Int?, cpu: Double?

    public init() {}

    public enum Level: String, Sendable { case good, fair, bad }

    /// WebKit draws a page at 60 frames a second at most.
    public static let mostFrames = 60.0

    // The limits for opening and answering are the ones Google publishes for every site (Core Web Vitals).
    public var opening: Level? { opens.map { Self.level($0, good: 2500, bad: 4000) } }
    public var answering: Level? { answers.map { Self.level($0, good: 200, bad: 500) } }
    public var moving: Level? { moves.map { $0.rounded() >= 50 ? .good : $0.rounded() < 30 ? .bad : .fair } }
    public var weighing: Level? { memory.map { Self.level(Double($0), good: 500 * 1_048_576, bad: 1_073_741_824) } }

    private static func level(_ value: Double, good: Double, bad: Double) -> Level {
        value <= good ? .good : value > bad ? .bad : .fair
    }

    /// The readings for the next document. A load of the same page keeps what opening took, to compare with.
    public func next(samePage: Bool) -> PageReadings {
        var next = PageReadings()
        if samePage { next.openedBefore = opens ?? openedBefore }
        return next
    }

    /// The readings in one line, as `kelp browser info` prints them. Nil while there are none.
    public var said: String? {
        func number(_ value: Double, _ digits: Int = 0) -> String { String(format: "%.\(digits)f", value) }
        func verdict(_ level: Level?) -> String { level.map { " (\($0.rawValue))" } ?? "" }
        let parts = [
            opens.map {
                "opens in \(number($0 / 1000, 1)) s" + verdict(opening)
                    + (openedBefore.map { ", was \(number($0 / 1000, 1)) s" } ?? "")
            },
            answers.map { "answers in \(number($0)) ms" + verdict(answering) },
            moves.map { "moves at \(number($0)) of 60 frames a second" + verdict(moving) },
            memory.map {
                "weighs \($0 / 1_048_576) MB" + verdict(weighing) + (cpu.map { ", \(number($0))% CPU" } ?? "")
            }
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
