import AppKit
import Core
import Foundation
import KelpKit

/// How a pane shows a terminal whose command Kelp's going down ended (`Session.runAgain`): the bar names the command
/// and offers Run Again, which runs it only on a click.
extension PaneView {
    /// The words on the bar of an ended terminal with something to run again, or nil.
    static func endedWords(_ session: Session) -> String? {
        guard let again = session.runAgain, let at = session.shellCommand?.cut else { return nil }
        return endedWords(again.shown, at: at, booted: booted())
    }

    /// "npm run dev ended when the Mac restarted" when the Mac started after it ended, or else "… when Kelp closed".
    static func endedWords(_ shown: String, at: Date, booted: Date?) -> String {
        booted.map { $0 > at } == true
            ? String(localized: "\(shown) ended when the Mac restarted")
            : String(localized: "\(shown) ended when Kelp closed")
    }

    /// When the Mac last started.
    static func booted() -> Date? {
        var time = timeval(), size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &time, &size, nil, 0) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(time.tv_sec) + TimeInterval(time.tv_usec) / 1_000_000)
    }

    @objc func runAgainTapped() { AgentActions(app).restart(sessionId, runAgain: true) }
}
