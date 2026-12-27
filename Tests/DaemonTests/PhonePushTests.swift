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

/// What the page sends with its subscription is kept.
@Test func aSubscriptionKeepsWhatThePhoneWantsToHear() {
    let point = Data(repeating: 4, count: 65).base64URL
    let sent = PushSubscription(
        .object([
            "endpoint": .string("https://web.push.apple.com/a"), "asks": .bool(false), "finishes": .bool(true),
            "keys": .object(["p256dh": .string(point), "auth": .string(Data(count: 16).base64URL)])
        ]))
    #expect(sent?.asks == false && sent?.finishes == true)
}

/// A finish is told apart from what needs you: a phone hears of it only if it asks to. One from before the choice, or
/// an older page's, hears what it always did.
@Test func aPhoneHearsOfAFinishOnlyIfItAsks() throws {
    var done = Session(cwd: "/", command: "x", status: .done)
    #expect(!PhonePush.finished(done))   // read as it finished: a routine's quiet run
    done.unread = true
    #expect(PhonePush.finished(done) && !PhonePush.worthTelling(done))
    for status in [AgentStatus.waiting, .error, .working, .idle] {
        #expect(!PhonePush.finished(Session(cwd: "/", command: "x", status: status)))
    }
    #expect(PhonePush.message(done, name: "Codex", place: "api", details: false).title == "Codex finished")
    // Its followed pull request can go in: it asks you, though the agent itself is done.
    var asking = done
    asking.follow = PRFollow(number: 8, title: "Mail", url: "", base: "main", project: "api")
    asking.follow?.state = .ready
    #expect(!PhonePush.finished(asking))
    #expect(PhonePush.message(asking, name: "Codex", place: "api", details: false).title == "Codex needs you")
    let keys = #""keys":{"p256dh":"","auth":""}"#
    for (choice, asks, finishes) in [
        ("", true, false), (#","asks":true,"finishes":true"#, true, true),
        (#","asks":false,"finishes":true"#, false, true)
    ] {
        let kept = try JSONDecoder().decode(
            PushSubscription.self, from: Data(#"{"endpoint":"https://push.apple.com/a",\#(keys)\#(choice)}"#.utf8))
        #expect(kept.takes(finished: false) == asks && kept.takes(finished: true) == finishes, "\(choice)")
    }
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
