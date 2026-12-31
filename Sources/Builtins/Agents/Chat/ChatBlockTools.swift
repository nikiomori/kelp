import DesignKit
import SwiftUI

/// Whether long lines of code go on under themselves, in every chat on this Mac.
enum CodeWrap { static let key = "chat.wrapsCode" }

extension View {
    /// Puts the buttons of a block of code or a table at its top right while it is pointed at: what it is in (`name`),
    /// Wrap Long Lines where lines can be long, and Copy.
    func blockTools(_ name: String? = nil, wraps: Binding<Bool>? = nil, copy: String, _ text: @escaping () -> String)
        -> some View
    {
        modifier(ChatBlockTools(name: name, wraps: wraps, copy: copy, text: text))
    }
}

private struct ChatBlockTools: ViewModifier {
    let name: String?, wraps: Binding<Bool>?, copy: String, text: () -> String
    @Environment(\.messageMenu) private var messageMenu
    @State private var pointed = false

    func body(content: Content) -> some View {
        content.overlay(alignment: .topTrailing) {
            HStack(spacing: Metrics.gapTight) {
                if let name {
                    Text(verbatim: name).font(.chat(TextSize.row)).foregroundStyle(.secondary)
                        .padding(.leading, Metrics.gapWide).textSelection(.disabled)
                }
                if let wraps {
                    Button {
                        wraps.wrappedValue.toggle()
                    } label: {
                        SymbolIcon("kelp.wrap", size: Metrics.iconSmall)
                    }
                    .buttonStyle(
                        IconButtonStyle(
                            String(localized: "Wrap Long Lines"), size: .row, isOn: wraps.wrappedValue))
                }
                Button {
                    copyText(text())
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(IconButtonStyle(copy, size: .row))
            }
            .floatingCard(radius: Metrics.radiusSM)
            .padding(Metrics.gap).opacity(pointed ? 1 : 0)
        }
        .onHover { pointed = $0 }
        .contextMenu {
            Button(copy) { copyText(text()) }
            messageMenu
        }
    }
}

/// What is wider than the chat scrolls sideways, and fades out at the side where it goes on.
struct ChatSideways<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var cut = Cut()

    private struct Cut: Equatable { var start = false, end = false }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            content.onGeometryChange(for: Cut.self) { room in
                let shown = room.bounds(of: .scrollView) ?? .zero
                return Cut(start: shown.minX > 1, end: shown.maxX < room.size.width - 1)
            } action: {
                cut = $0
            }
        }
        .mask {
            HStack(spacing: 0) {
                side(cut.start, from: .leading)
                Color.black
                side(cut.end, from: .trailing)
            }
        }
    }

    private func side(_ isCut: Bool, from edge: UnitPoint) -> some View {
        LinearGradient(
            colors: [isCut ? .clear : .black, .black], startPoint: edge,
            endPoint: edge == .leading ? .trailing : .leading
        )
        .frame(width: Metrics.pageInset)
    }
}
