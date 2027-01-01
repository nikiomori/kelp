import Core
import CoreUsage
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinAgents

private let now = Date()
private func line(_ resets: String?, left: TimeInterval?, kind: String = "week") -> UsageView.Line {
    UsageView.Line(
        label: kind, used: 0.4, resets: resets, resetAt: left.map { now + $0 }, window: UsageGet.window(kind),
        kind: kind)
}
private let week = 7 * 86400.0

/// What the limits share is said once, under them: a reset every limit has, and the tick's even pace when it's the
/// same for all. A reset they don't share stays under each bar, and then the foot says only what the tick is.
@MainActor
@Test(
    arguments: [
        ([line("Tue 5:00 AM", left: week / 2)], true, "Resets Tue 5:00 AM · the tick is an even pace, 50%"),
        (
            [line("Tue 5:00 AM", left: week / 2), line("Tue 5:00 AM", left: week / 2)], true,
            "Both reset Tue 5:00 AM · the tick is an even pace, 50%"
        ),
        (
            [line("Tue", left: week / 2), line("Tue", left: week / 2), line("Tue", left: week / 2)], false,
            "All reset Tue"
        ),
        ([line("3:00 PM", left: 3600, kind: "session"), line("Tue", left: week / 2)], true, "The tick is an even pace"),
        ([line("3:00 PM", left: 3600, kind: "session"), line("Tue", left: week / 2)], false, nil),
        ([line(nil, left: nil)], true, nil)
    ])
func whatTheLimitsShareIsSaidOnce(lines: [UsageView.Line], pace: Bool, foot: String?) {
    #expect(UsageView.Details.foot(lines, pace: pace, now: now) == foot)
}

/// The caption says when the numbers were read, and past half an hour that they may be out of date.
@MainActor
@Test(arguments: [(10.0, "read just now"), (300.0, "read 5m ago"), (10_800.0, "read 3h ago · may be out of date")])
func theCaptionSaysWhenTheNumbersWereRead(ago: TimeInterval, said: String) {
    let row = UsageView.Row(id: "a", name: "A", fullName: "A", readAt: Date().addingTimeInterval(-ago))
    #expect(UsageView.Details.read(row) == said)
}
