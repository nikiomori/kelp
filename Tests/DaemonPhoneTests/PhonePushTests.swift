import Core
import CryptoKit
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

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

/// RFC 8291, Appendix A.
@Test func aPushIsSealedAsRFC8291Says() throws {
    let to = try #require(
        PushSubscription(
            try json(
                #"{"endpoint":"https://web.push.apple.com/x","keys":{"p256dh":"BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4","auth":"BTBZMqHH6r4Tts7J_aSIgg"}}"#
            )))
    let mine = try P256.KeyAgreement.PrivateKey(
        rawRepresentation: try #require(Data(base64URL: "yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw")))
    let body = try WebPush.body(
        Data("When I grow up, I want to be a watermelon".utf8), to: to, mine: mine,
        salt: try #require(Data(base64URL: "DGv6ra1nlYgDCS1FRnbzlw")))
    #expect(
        body.base64URL
            == "DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN"
    )
    #expect(try WebPush.body(Data("x".utf8), to: to) != (try WebPush.body(Data("x".utf8), to: to)))   // a new key and salt each
}

/// The push service takes the post as this Mac's: a token for that service alone, signed by the key the phone was given.
@Test func aPushIsSignedForItsService() throws {
    let key = P256.Signing.PrivateKey(), now = Date(timeIntervalSince1970: 1_800_000_000)
    let url = try #require(URL(string: "https://fcm.googleapis.com/fcm/send/abc"))
    let header = try WebPush.authorization(for: url, key: key, now: now)
    let match = try #require(header.wholeMatch(of: /vapid t=([\w-]+)\.([\w-]+)\.([\w-]+), k=([\w-]+)/))
    #expect(Data(base64URL: String(match.4)) == key.publicKey.x963Representation)
    #expect(
        try json(String(decoding: try #require(Data(base64URL: String(match.1))), as: UTF8.self))
            == (try json(#"{"typ":"JWT","alg":"ES256"}"#)))
    #expect(
        try json(String(decoding: try #require(Data(base64URL: String(match.2))), as: UTF8.self))
            == (try json(#"{"aud":"https://fcm.googleapis.com","exp":1800043200,"sub":"https://kelpide.com"}"#)))
    let signature = try P256.Signing.ECDSASignature(rawRepresentation: try #require(Data(base64URL: String(match.3))))
    #expect(key.publicKey.isValidSignature(signature, for: Data("\(match.1).\(match.2)".utf8)))
}

/// A phone names where its pushes go: only the browsers' own push services, so it can't aim this Mac elsewhere.
@Test func onlyABrowsersPushServiceIsASubscription() throws {
    let point = Data(repeating: 4, count: 65).base64URL, auth = Data(repeating: 1, count: 16).base64URL
    func subscription(_ endpoint: String, _ p256dh: String = point, _ auth: String = auth) throws -> PushSubscription? {
        PushSubscription(try json(#"{"endpoint":"\#(endpoint)","keys":{"p256dh":"\#(p256dh)","auth":"\#(auth)"}}"#))
    }
    #expect(try subscription("https://web.push.apple.com/QGk")?.endpoint == "https://web.push.apple.com/QGk")
    #expect(try subscription("https://fcm.googleapis.com/fcm/send/a") != nil)
    #expect(try subscription("https://updates.push.services.mozilla.com/wpush/v2/a") != nil)
    #expect(try subscription("https://db5p.notify.windows.com/w/?token=a") != nil)
    #expect(try subscription("http://web.push.apple.com/a") == nil)
    #expect(try subscription("https://push.apple.com.evil.example/a") == nil)
    #expect(try subscription("https://evilpush.apple.com/a") == nil)
    #expect(try subscription("https://localhost:8080/a") == nil)
    #expect(try subscription("https://evil.example/@web.push.apple.com") == nil)
    #expect(try subscription("https://web.push.apple.com/a", Data(count: 64).base64URL) == nil)
    #expect(try subscription("https://web.push.apple.com/a", point, Data(count: 15).base64URL) == nil)
    #expect(PushSubscription(nil) == nil && PushSubscription(.object([:])) == nil)
}
