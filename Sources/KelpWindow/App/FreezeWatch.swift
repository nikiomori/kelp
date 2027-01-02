import AppKit
import Core
@_spi(Window) import KelpKit
import os

/// Notes where the main thread is stuck when Kelp stops answering. macOS often keeps nothing of a freeze, and a force
/// quit leaves no crash report. It runs only while Kelp is the app in front (`follow`), so no clock runs otherwise.
/// Limit: a force quit in a freeze's first 4 to 6 seconds comes before its report.
final class FreezeWatch: @unchecked Sendable {   // what changes is touched on `queue` alone
    /// The reports of Kelp's last freezes, a file each.
    static let folder = Paths.root.appendingPathComponent("freezes")
    static let kept = 5

    /// Has the watched thread run a block as soon as it can.
    typealias Ask = @Sendable (@escaping @Sendable () -> Void) -> Void

    private let queue = DispatchQueue(label: "dev.kelp.freeze", qos: .userInitiated)
    private let ask: Ask, every: TimeInterval, record: @Sendable () -> Void
    private var timer: DispatchSourceTimer?
    /// Whether an answer is awaited, and at how many ticks it still hadn't come.
    private var asked = false, missed = 0

    init(
        every: TimeInterval = 2, ask: @escaping Ask = FreezeWatch.askMain, record: @escaping @Sendable () -> Void
    ) {
        (self.every, self.ask, self.record) = (every, ask, record)
    }

    /// Watches the main thread, on which this is called.
    @MainActor static func start() {
        let main = ThreadStack.current()
        FreezeWatch { report(main) }.follow()
    }
    func follow(_ center: NotificationCenter = .default) {
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in
            self.start()   // kept for the app's whole run
        }
        center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: nil) { _ in
            self.stop()
        }
    }
    private func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: every, leeway: .milliseconds(Int(every * 100)))
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            self.timer = timer
        }
    }
    private func stop() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
        }
    }

    /// Whether it watches now.
    var running: Bool { queue.sync { timer != nil } }

    /// Through the run loop, not the main queue: a menu or a dialog opened from a block of that queue holds the queue
    /// up for as long as it's open, while Kelp answers.
    static let askMain: Ask = { answer in
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue, answer)
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    /// Asks for a sign of life. Two ticks without one are a freeze, which is recorded once. Ticks stop while the Mac
    /// sleeps, so sleep doesn't count.
    private func tick() {
        guard !asked else {
            missed += 1
            if missed == 2 { record() }
            return
        }
        asked = true
        let since = DispatchTime.now().uptimeNanoseconds
        ask { [self] in
            let took = Double(DispatchTime.now().uptimeNanoseconds - since) / 1e9
            queue.async { self.answered(after: took) }
        }
    }
    private func answered(after took: TimeInterval) {
        if missed >= 2 {
            Logger.kelp("freeze").error("Kelp answers again after \(took, format: .fixed(precision: 1)) s")
        }
        (asked, missed) = (false, 0)
    }

    // MARK: the report

    /// Writes what the stuck thread does now to a file in `folder`, and lets the oldest files go. What all threads do
    /// comes after it once `sample` is done: on a Mac that hasn't run it for a while that can take a minute or fail.
    static func report(
        _ stuck: ThreadStack, in folder: URL = folder, at date: Date = .now,
        sample: (URL) throws -> Void = FreezeWatch.sample
    ) {
        let log = Logger.kelp("freeze"), files = FileManager.default
        let style = Date.ISO8601FormatStyle(dateTimeSeparator: .space, timeSeparator: .omitted, timeZone: .current)
        let name = date.formatted(style.year().month().day().time(includingFractionalSeconds: false))
        let file = folder.appendingPathComponent(name + ".txt")
        var text = "\(GeneralSettings.name) stopped answering. Its main thread:\n\n"
        text += stuck.calls().joined(separator: "\n") + "\n"
        log.attempt("writing a freeze's report") {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
            log.error("Kelp doesn't answer: \(file.path, privacy: .public)")
            let all = try files.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".txt") }.sorted()
            for old in all.dropLast(kept) { try files.removeItem(at: folder.appendingPathComponent(old)) }
        }
        log.attempt("sampling a freeze") {
            let threads = files.temporaryDirectory.appendingPathComponent("kelp-freeze-\(getpid()).txt")
            try sample(threads)
            text += "\n" + (try String(contentsOf: threads, encoding: .utf8))
            try files.removeItem(at: threads)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    /// Has macOS's own `sample` write the stacks of all threads over a second. They name functions and the
    /// programs' paths, never what is on screen.
    static func sample(to file: URL) throws {
        let out = try Subprocess.run(
            ["/usr/bin/sample", "\(getpid())", "1", "-mayDie", "-file", file.path], cwd: "/",
            env: ProcessInfo.processInfo.environment, timeLimit: 60)
        guard out.status == 0 else {
            throw CocoaError(
                .fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "sample ended with \(out.status)"])
        }
    }
}
