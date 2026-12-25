import AppKit
import DesignKit
import Observation
import SwiftUI

/// Which page of Agents Overview is shown, and whether it was opened from a line on Now, which is then a step back.
@MainActor @Observable
final class OverviewPlace {
    enum Page: Int, CaseIterable {
        case now, today, week
        var title: String {
            switch self {
            case .now: String(localized: "Now")
            case .today: String(localized: "Today")
            case .week: String(localized: "7 Days")
            }
        }
    }
    private(set) var page: Page
    private(set) var fromNow = false

    init(_ page: Page = .now) { self.page = page }

    /// The page picked with the switch, which is its own way back.
    func show(_ page: Page) { (self.page, fromNow) = (page, false) }
    /// Today, by the line on Now that says what is done.
    func openToday() { (page, fromNow) = (.today, true) }
    /// Goes back to Now where that is a step back. False where it isn't.
    @discardableResult func back() -> Bool {
        guard fromNow else { return false }
        show(.now)
        return true
    }
}

/// Agents Overview's page as a view that fills the room it's given and asks for none. Esc in it goes back to Now.
final class OverviewPageHost: NSHostingView<AnyView> {
    private let place: OverviewPlace

    init(_ page: some View, place: OverviewPlace) {
        self.place = place
        super.init(
            rootView: AnyView(page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)))
        sizingOptions = []
    }
    @available(*, unavailable) required init(rootView: AnyView) { fatalError("made with a place") }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a nib") }

    override var acceptsFirstResponder: Bool { true }
    /// SwiftUI's view keeps Esc to itself, so it is taken before that.
    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "\u{1b}", place.back() { return }
        super.keyDown(with: event)
    }
}

/// The line under a list that is folded, "9 more", or under one unfolded, "Show Less".
struct FoldLine: View {
    /// How many rows are folded; 0 once they are shown.
    let rest: Int
    /// What the folded rows cost together, at the line's end.
    var amount = ""
    var font = TextSize.caption
    let indent: CGFloat, height: CGFloat
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack {
                if rest > 0 { Text("\(rest) more") } else { Text("Show Less") }
                Spacer(minLength: 0)
                Text(amount)
            }
            .font(.ui(font).monospacedDigit()).foregroundStyle(.secondary)
            .padding(.leading, indent).padding(.trailing, Metrics.inset)
            .frame(minHeight: height).contentShape(Rectangle())
        }
        .buttonStyle(PointerButtonStyle(flush: true))
    }

    /// How many of `count` rows to show folded to `most`. One row more than fits is shown rather than folded: the line
    /// would take its place.
    static func shown(_ count: Int, most: Int) -> Int { count == most + 1 ? count : min(count, most) }
}
