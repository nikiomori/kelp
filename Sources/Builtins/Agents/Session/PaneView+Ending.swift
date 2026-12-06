import Core
import Foundation

/// How the bar under an ended session says how it ended, by its exit code (`Session.exitCode`, 128 plus the signal
/// when a signal ended it).
extension PaneView {
    /// "Ended" for code 0, "Exited with code 2", "Crashed: segmentation fault" for a signal that crashes a program, and
    /// "Stopped" for any other signal (Stop or closing it from Kelp, ⌃C). "Session ended" when the code isn't known.
    /// Limit: a program that exits with 129 or more by itself reads as crashed or stopped, as in `endedWithError`.
    /// "Ended" and "Stopped" have keys of their own, so that each agrees with "session" where words have a gender.
    static func endingWords(exitCode: Int?) -> String {
        switch exitCode {
        case nil: String(localized: "Session ended")
        case 0?: String(localized: "Ended (session)", defaultValue: "Ended")
        case let code? where code <= 128: String(localized: "Exited with code \(code)")
        case let code?:
            crash(Int32(code - 128)).map { String(localized: "Crashed: \($0)") }
                ?? String(localized: "Stopped (session)", defaultValue: "Stopped")
        }
    }

    /// The words the shell prints for a signal that crashes a program, or nil for one that stops it.
    static func crash(_ signal: Int32) -> String? {
        switch signal {
        case SIGSEGV: String(localized: "segmentation fault")
        case SIGBUS: String(localized: "bus error")
        case SIGILL: String(localized: "illegal hardware instruction")
        case SIGABRT: String(localized: "abort")
        case SIGFPE: String(localized: "floating point exception")
        case SIGTRAP: String(localized: "trace trap")
        default: nil
        }
    }
}
