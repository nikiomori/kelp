import SwiftUI

/// `EmptyStateView` for a SwiftUI page: the same block (a 28 pt icon at the chrome's weight, a semibold title, a line
/// saying what to do, a button or two), raised a little above the middle as it is there. SwiftUI's own
/// `ContentUnavailableView` draws a bigger icon and title, so a SwiftUI tab's empty state looked like another app's
/// beside a panel's.
/// `lifted: false` gives the block alone, for an empty state that sits over other content instead of filling the page.
/// As there, `fix` is a command or a tool's own words that fix it (selectable, monospaced), Kelp's own drawing stands
/// in for a symbol it has one for (`Glyph`), and the block fades in rather than flashing up.
public struct EmptyState<Description: View, Actions: View>: View {
    private let title: String
    private let symbol: String
    private let lifted: Bool
    private let fix: String?
    private let description: Description
    private let actions: Actions
    @State private var shown = false

    public init(
        _ title: String, symbol: String, lifted: Bool = true, fix: String? = nil,
        @ViewBuilder description: () -> Description, @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.symbol = symbol
        self.lifted = lifted
        self.fix = fix
        self.description = description()
        self.actions = actions()
    }

    public var body: some View {
        let block = VStack(spacing: Metrics.gapWide) {
            icon.foregroundStyle(.tertiary)
            VStack(spacing: Metrics.gap) {
                Text(title).font(.ui(TextSize.body, weight: .semibold))
                description.font(.ui(TextSize.body)).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            if let fix, !fix.isEmpty {
                Text(fix).font(.uiMono(TextSize.caption)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .textSelection(.enabled)
            }
            HStack(spacing: Metrics.gapWide) { actions }
        }
        .padding(.horizontal, Metrics.inset + 4)
        .opacity(shown ? 1 : 0)
        .onAppear { withAnimation(.easeOut(duration: Motion.duration(Motion.fast))) { shown = true } }
        if lifted {
            block.offset(y: -Metrics.emptyLift).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            block.frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var icon: some View {
        if let glyph = Glyph.image(symbol, size: Metrics.iconEmpty + 4) {
            Image(nsImage: glyph).renderingMode(.template)
        } else {
            Image(systemName: symbol).font(.symbol(Metrics.iconEmpty))
        }
    }
}

extension EmptyState where Actions == EmptyView {
    public init(
        _ title: String, symbol: String, lifted: Bool = true, fix: String? = nil,
        @ViewBuilder description: () -> Description
    ) {
        self.init(title, symbol: symbol, lifted: lifted, fix: fix, description: description) { EmptyView() }
    }
}
extension EmptyState where Description == EmptyView, Actions == EmptyView {
    public init(_ title: String, symbol: String, lifted: Bool = true) {
        self.init(title, symbol: symbol, lifted: lifted) { EmptyView() }
    }
}
