import Agents
import Core
import Foundation

extension LiveSession.State {
    /// Reads the programs' ways back (OSC 7577, `ProgramResume`) in a chunk of output, with the terminal's token. The
    /// last one taken is the terminal's (`Session.resume`). A report from a program that isn't the shell's own child
    /// and the user's (`owns`: one under another program, or run as someone else) is turned down, and so is one Kelp
    /// can't take, which ends the program's record. The folder is the one said, or else the program's own (`folder`).
    /// Returns whether the record changed.
    @discardableResult
    mutating func readResume(
        _ text: String, _ data: Data, at now: Date = Date(), owns: (Int32) -> Bool, folder: (Int32) -> String?
    ) -> Bool {
        guard let token = resumeToken, data.range(of: Data(ProgramResume.prefix.utf8)) != nil || !resumeCarry.isEmpty
        else { return false }
        let before = record.resume
        for body in ProgramResume.scan(text, carry: &resumeCarry) {
            guard let report = ProgramResume.read(body, token: token, now: now) else { continue }   // not proven
            switch report {
            case .resume(let pid, let time, _, _) where resumeTimes[pid].map({ time < $0 }) == true: continue
            case .clear(let pid, let time) where resumeTimes[pid].map({ time < $0 }) == true: continue
            case .resume(let pid, let time, let argv, let cwd) where owns(pid):
                resumeTimes[pid] = time
                record.resume = ResumeCommand(
                    argv: argv, cwd: cwd ?? folder(pid), cwdSaid: cwd != nil, pid: Int(pid), at: now)
            case .clear(let pid, let time):
                resumeTimes[pid] = time
                if record.resume?.pid == Int(pid) { record.resume = nil }
            case .resume(let pid, _, _, _), .rejected(let pid?):
                if record.resume?.pid == Int(pid) { record.resume = nil }
            case .rejected(nil): break
            }
        }
        return record.resume != before
    }
}
