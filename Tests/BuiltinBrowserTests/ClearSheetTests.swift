import AppKit
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinBrowser
@testable import DesignKit

/// The periods the sheet offers, and where each starts.
@Test func aPeriodStartsWhereItSays() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
    let now = Date(timeIntervalSince1970: 1_800_000_000)   // 17:00 there
    let starts = ClearPeriod.allCases.map { $0.start(now: now, calendar: calendar) }
    #expect(starts == [now - 3600, now - 17 * 3600, now - 604_800, .distantPast])
}

extension OneAtATime {
    /// History alone is ticked, for the last hour. With nothing ticked there is nothing to clear.
    @MainActor @Test func aQuickClearSignsNobodyOut() throws {
        _ = NSApplication.shared
        let sheet = ClearSheet(), clear = try #require(sheet.alert.buttons.first)
        #expect(sheet.picks == .history && sheet.period.titleOfSelectedItem == "The last hour" && clear.isEnabled)
        click(sheet.boxes[0])
        #expect(sheet.picks.isEmpty && !clear.isEnabled)
        click(sheet.boxes[1])
        click(sheet.boxes[2])
        #expect(sheet.picks == [.cookies, .copies] && clear.isEnabled && clear.hasDestructiveAction)
    }
}
