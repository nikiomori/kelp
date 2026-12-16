import SwiftUI

/// The ⓘ beside a row's title. It shows the row's whole help on hover, or in a card under it on a click, so the row
/// stays one line: a paragraph under a control is what this stands in for, in Settings' rows and in a built-in's own
/// screen.
public struct HelpMark: View {
    private let text: String
    @State private var shown = false
    private static let overhang: CGFloat = 3   // the button past the text, above and below: the row keeps its height
    public init(text: String) { self.text = text }
    public var body: some View {
        Button {
            shown.toggle()
        } label: {
            Image(systemName: "info.circle").font(.symbol()).foregroundStyle(.secondary)
        }
        .buttonStyle(PointerButtonStyle(flush: true)).padding(.vertical, -Self.overhang)
        .help(text)
        // Named as the system's ⓘ is, with the help as its hint: as its name, the whole paragraph was read first.
        .accessibilityLabel(String(localized: "More Info"))
        .accessibilityHint(text)
        .kelpCard(isPresented: $shown, below: true) {
            Text(text).font(.ui(TextSize.row)).fixedSize(horizontal: false, vertical: true)
                .frame(width: Metrics.popoverWidth, alignment: .leading).padding(Metrics.inset)
        }
    }
}
