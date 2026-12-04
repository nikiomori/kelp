import Agents
import CryptoKit
import Foundation
import Testing

private let token = "dummy-token-replace-me"
private let now = Date(timeIntervalSince1970: 1_795_543_200)

/// A report's body signed as a program signs it: the SHA-256 of the body, ":" and the token.
private func signed(_ body: String, key: String = token) -> String {
    body + ":mac=" + SHA256.hash(data: Data((body + ":" + key).utf8)).map { String(format: "%02x", $0) }.joined()
}
private func b64(_ text: String) -> String { Data(text.utf8).base64EncodedString() }
private let nvim = [b64("nvim"), b64("-S"), b64("/s.vim")].joined(separator: ",")

/// The spec's example: its `mac` is the hash of the rest of the body, ":" and the token.
@Test func theSpecsExampleIsRead() {
    let body = "pid=74877:time=1795543200:clear=1:mac=c30603369f98fef581a4098be889175b0c74f0641e49f8b25f4326cb38f97c93"
    #expect(ProgramResume.read(body, token: token, now: now) == .clear(pid: 74877, time: 1_795_543_200))
}

/// What a report comes to: taken, ignored (nil: not proven, or out of time) or turned down, which ends its program's
/// record.
@Test(arguments: [
    (signed("pid=7:time=1795543200:argv=\(nvim)"), ProgramResume.Report.resume(
        pid: 7, time: 1_795_543_200, argv: ["nvim", "-S", "/s.vim"], cwd: nil)),
    (signed("argv=bnZpbQ:cwd=\(b64("/w")):pid=7:time=1795543141"),
        .resume(pid: 7, time: 1_795_543_141, argv: ["nvim"], cwd: "/w")),   // no padding, 59 s old, any order
    (signed("pid=7:time=1795543200:argv=\(b64("echo")),,\(b64("$(id); x"))"),
        .resume(pid: 7, time: 1_795_543_200, argv: ["echo", "", "$(id); x"], cwd: nil)),
    (signed("pid=7:time=1795543200:argv=\(nvim):later=1"), .resume(
        pid: 7, time: 1_795_543_200, argv: ["nvim", "-S", "/s.vim"], cwd: nil)),   // a key it doesn't need
    (signed("pid=7:time=1795543200:clear=1"), .clear(pid: 7, time: 1_795_543_200)),
    (signed("pid=7:time=1795543200:argv=\(nvim)", key: "another-token-entirely"), nil),
    ("pid=7:time=1795543200:argv=\(nvim)", nil),   // no mac
    (signed("pid=7:time=1795543139:argv=\(nvim)"), nil),   // 61 s old
    (signed("pid=7:time=1795543261:argv=\(nvim)"), nil),   // 61 s ahead
    (signed("pid=7:argv=\(nvim)"), nil),   // no time
    (signed("pid=7:time=1795543200:argv=\(nvim):need=later"), .rejected(pid: 7)),
    (signed("pid=7:time=1795543200:argv=\(nvim):argv=\(nvim)"), .rejected(pid: 7)),
    (signed("pid=7:time=1795543200:argv=\(nvim):clear=1"), .rejected(pid: 7)),
    (signed("pid=7:time=1795543200"), .rejected(pid: 7)),
    (signed("pid=7:time=1795543200:argv=\(nvim):cwd=\(b64("w"))"), .rejected(pid: 7)),   // a relative folder
    (signed("pid=7:time=1795543200:argv=\(b64("-rf"))"), .rejected(pid: 7)),
    (signed("pid=7:time=1795543200:argv="), .rejected(pid: 7)),
    (signed("pid=7:time=1795543200:argv=\(b64("a\nb"))"), .rejected(pid: 7)),   // a control character
    (signed("pid=7:time=1795543200:argv=bnZpbQ="), .rejected(pid: 7)),   // padding, but wrong
    (signed("pid=7:time=1795543200:argv=//79"), .rejected(pid: 7)),   // not UTF-8
    (signed("pid=7:time=1795543200:argv=\(nvim):bad"), .rejected(pid: 7)),
    (signed("pid=0:time=1795543200:argv=\(nvim)"), .rejected(pid: nil))
] as [(String, ProgramResume.Report?)])
func aReportIsTakenIgnoredOrTurnedDown(body: String, report: ProgramResume.Report?) {
    #expect(ProgramResume.read(body, token: token, now: now) == report)
}

/// Reports come amid output, cut anywhere; a token is new each time and long enough.
@Test func reportsAreFoundAcrossReadsAndTokensDiffer() {
    var carry = ""
    let body = signed("pid=7:time=1795543200:clear=1")
    let wire = "out\u{1B}]7577;" + body + "\u{1B}\\more"
    let cut = wire.index(wire.startIndex, offsetBy: 30)
    #expect(ProgramResume.scan(String(wire[..<cut]), carry: &carry).isEmpty)
    #expect(ProgramResume.scan(String(wire[cut...]), carry: &carry) == [body])
    let a = ProgramResume.token(), b = ProgramResume.token()
    #expect(a != b && a.count == 32 && a.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
}
