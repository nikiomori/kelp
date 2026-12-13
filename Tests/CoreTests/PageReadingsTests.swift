import Foundation
import Testing

@testable import Core

/// Each reading is judged on its own limits, and nothing is judged before the page gave it.
@Test(
    arguments: [
        ("opens", 2500, .good), ("opens", 2501, .fair), ("opens", 4000, .fair), ("opens", 4001, .bad),
        ("answers", 200, .good), ("answers", 201, .fair), ("answers", 500, .fair), ("answers", 501, .bad),
        ("moves", 49.6, .good), ("moves", 49.4, .fair), ("moves", 30, .fair), ("moves", 29.4, .bad),
        ("memory", 500 * 1_048_576, .good), ("memory", 501 * 1_048_576, .fair), ("memory", 1_073_741_825, .bad)
    ] as [(String, Double, PageReadings.Level)])
func aReadingIsJudgedByItsLimit(which: String, value: Double, level: PageReadings.Level) {
    var readings = PageReadings()
    #expect([readings.opening, readings.answering, readings.moving, readings.weighing] == [nil, nil, nil, nil])
    switch which {
    case "opens": readings.opens = value
    case "answers": readings.answers = value
    case "moves": readings.moves = value
    default: readings.memory = Int(value)
    }
    #expect([readings.opening, readings.answering, readings.moving, readings.weighing].compactMap { $0 } == [level])
}

/// The same page loaded again remembers what opening took, also over a load that never got to show anything. Another
/// page starts with nothing.
@Test func aReloadKeepsWhatOpeningTook() {
    var readings = PageReadings()
    readings.opens = 600
    readings.answers = 900
    let again = readings.next(samePage: true)
    #expect(again.openedBefore == 600 && again.opens == nil && again.answers == nil)
    #expect(again.next(samePage: true).openedBefore == 600)
    #expect(readings.next(samePage: false) == PageReadings())
}

/// `kelp browser info` prints the readings there are in one line under the page's, and nothing when there are none.
@Test func infoPrintsHowThePageRuns() throws {
    var readings = PageReadings()
    #expect(readings.said == nil)
    readings.opens = 840
    readings.openedBefore = 600
    readings.answers = 620
    readings.moves = 58.2
    readings.memory = 210 * 1_048_576
    readings.cpu = 3.1
    let answer = JSONValue.object([
        "title": "Shop", "url": "http://localhost/", "runs": .string(try #require(readings.said)),
        "page": "- button \"Buy\""
    ])
    #expect(
        BrowserWords.text(.info, "", answer) == """
            page "Shop" http://localhost/
            opens in 0.8 s (good), was 0.6 s · answers in 620 ms (bad) · moves at 58 of 60 frames a second (good) \
            · weighs 210 MB (good), 3% CPU
            - button "Buy"
            """)
}
