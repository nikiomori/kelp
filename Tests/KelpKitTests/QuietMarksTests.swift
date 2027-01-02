import AppKit
import Core
import DesignKit
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit

/// A tab shows the context pie only from its first level on (half the window), and a tab's title keeps about twelve
/// letters.
@MainActor @Test func aTabsContextPieWaitsForItsFirstLevelAndItsTitleKeepsTwelveLetters() {
    let use = { (used: Int) in SessionContextWindow.Usage(used: used, window: 200_000) }
    #expect([90_000, 100_000, 150_000].map { ContextMeter.shows(use($0)) } == [false, true, true])
    let font = NSFont.ui(12), twelve = TabButton.minTitle(String(repeating: "n", count: 12), font: font)
    #expect(TabButton.minTitle("zsh", font: font) < twelve)
    #expect(TabButton.minTitle("Refactor the login screen", font: font) == twelve)
}

/// VoiceOver hears the context pie as a level that says how much is used, as the tooltip does.
@MainActor @Test func voiceOverHearsHowFullTheContextIs() {
    let meter = ContextMeter()
    meter.usage = .init(used: 160_000, window: 200_000)
    #expect(meter.isAccessibilityElement() && meter.accessibilityRole() == .levelIndicator)
    #expect((meter.accessibilityValue() as? String)?.contains("160k") == true)
}

/// VoiceOver hears what a section's count counts: a bare "2" says nothing. Text that isn't a number is read as it is.
@MainActor @Test func voiceOverHearsWhatASectionsCountCounts() {
    let capsule = CountCapsule()
    capsule.text = "2"
    let said = capsule.accessibilityLabel() ?? ""
    #expect(capsule.isAccessibilityElement() && said.contains("2") && said.count > 1)
    capsule.text = "all"
    #expect(capsule.accessibilityLabel() == "all")
}
