import AppKit
import DesignKit
import SwiftUI
import Testing

@testable import KelpKit

/// A part of the start page that hides (Templates once the last is deleted, the plan warning, Run) leaves its picture
/// fading where it stood while the parts after it slide up; one that stays leaves none, and under Reduce Motion
/// nothing fades.
@MainActor @Test(arguments: [(true, false, 1), (false, false, 0), (true, true, 0)])
func aPartThatHidesLeavesItsPicture(hides: Bool, reduced: Bool, ghosts: Int) {
    let page = NSStackView(views: [NSTextField(labelWithString: "Templates"), NSTextField(labelWithString: "Run")])
    page.orientation = .vertical
    page.detachesHiddenViews = true
    let window = onScreen(page, reduced: reduced)
    defer { offScreen(window) }
    page.layoutSubtreeIfNeeded()
    let part = page.arrangedSubviews[0]
    part.settleInPage { part.hideInPage(hides) }
    #expect(part.isHidden == hides)
    #expect(page.subviews.filter { !page.arrangedSubviews.contains($0) }.count == ghosts)
}

/// A sheet's field names sit in a column of one width, whatever the longest is, so the fields don't move when Repeat's
/// Hourly brings "At minute".
@MainActor @Test func aSheetsFieldsStayPutWhenALongerNameComes() {
    func width(_ name: String) -> CGFloat {
        let form = Form { Text("09:00").formField(Text(name)) }.formStyle(.columns)
        return NSHostingView(rootView: form).fittingSize.width
    }
    #expect(width("At") == width("At minute"))
}
