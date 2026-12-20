import Core
import Foundation
import Testing

@testable import Daemon

@Test func onlyAnHttpAddressIsAChannel() {
    #expect(PhonePush.url("https://ntfy.sh/kelp-abc")?.host == "ntfy.sh")
    #expect(PhonePush.url(" http://10.0.0.1/t ") != nil)
    #expect(PhonePush.url("") == nil)
    #expect(PhonePush.url("ntfy.sh/topic") == nil)
    #expect(PhonePush.url("file:///etc/passwd") == nil)
    #expect(PhonePush.url(nil) == nil)
}

@Test func whatStandsStillIsWorthTelling() {
    #expect(PhonePush.worthTelling(Session(cwd: "/", command: "x", status: .waiting)))
    #expect(PhonePush.worthTelling(Session(cwd: "/", command: "x", status: .error)))
    #expect(!PhonePush.worthTelling(Session(cwd: "/", command: "x", status: .done)))
    #expect(!PhonePush.worthTelling(Session(cwd: "/", command: "x", status: .working)))
}

@Test(arguments: [
    (waited: 0.0, away: false, next: PhonePush.Next.wait(600)),
    (waited: 0.0, away: true, next: .wait(600)),
    (waited: 200, away: true, next: .wait(400)),
    (waited: 600, away: true, next: .send),
    (waited: 600, away: false, next: .wait(30)),
    (waited: 5000, away: false, next: .wait(30)),
    (waited: 5000, away: true, next: .send)
])
func aQuestionAskedWhileHereWaitsThenGoesOnceYouLeave(waited: TimeInterval, away: Bool, next: PhonePush.Next) {
    #expect(PhonePush.next(waited: waited, away: away) == next)
}

/// Asked while you're at the Mac, you leave at minute 6 without answering: you count as away from minute 11, after the
/// first look at minute 10, and the push still goes out then.
@Test func aQuestionReachesThePhoneWhenYouLeaveAfterTheFirstLook() {
    let left: TimeInterval = 360
    var time: TimeInterval = 0
    var sent: TimeInterval?
    while sent == nil, time < 3600 {
        switch PhonePush.next(waited: time, away: time - left >= PhonePush.awayAfter) {
        case .send: sent = time
        case .wait(let wait): time += wait
        }
    }
    #expect(sent == left + PhonePush.awayAfter)
}

@Test func aMessageLeavesOutWhatTheAgentSaidUnlessAsked() {
    let s = Session(cwd: "/", command: "x", status: .waiting, summary: "Allow rm -rf build?")
    #expect(PhonePush.message(s, name: "Codex", place: "api", details: false) == ("Codex needs you", "api"))
    #expect(PhonePush.message(s, name: "Codex", place: "api", details: true).body == "api: Allow rm -rf build?")
}

@Test func aMuteCountsUntilItsDate() {
    let now = Date()
    let mutes = JSONValue.object([
        "w": .double(now.timeIntervalSince1970 + 60), "old": .double(now.timeIntervalSince1970 - 60)
    ])
    #expect(PhonePush.muted(mutes, ["s", "w"], now: now))
    #expect(!PhonePush.muted(mutes, ["old", nil], now: now))
    #expect(!PhonePush.muted(nil, ["w"], now: now))
}

@Test func theTitleGoesInTheQuerySoAnyTextFits() throws {
    let url = try #require(URL(string: "https://ntfy.sh/t"))
    let r = try #require(PhonePush.request(url, title: "Клод needs you", body: "api"))
    #expect(r.httpMethod == "POST")
    #expect(r.httpBody == Data("api".utf8))
    #expect(r.url?.query?.contains("title=") == true)
}
