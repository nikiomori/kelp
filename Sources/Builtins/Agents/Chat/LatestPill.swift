import DesignKit
import SwiftUI

/// Over the foot of a conversation scrolled up: back to its end.
struct LatestPill: View {
    let isShown: Bool, action: () -> Void

    var body: some View {
        ZStack {
            if isShown {
                Button(action: action) {
                    HStack(spacing: Metrics.gapTight) {
                        Image(systemName: "arrow.down").font(.symbol(Metrics.iconSmall))
                        Text("Latest").font(.chat(TextSize.row, weight: .medium))
                    }
                    .padding(.horizontal, Metrics.inset).frame(height: ChatText.of(Metrics.row))
                    .floatingCard(radius: ChatText.of(Metrics.row) / 2)
                }
                .buttonStyle(PointerButtonStyle(flush: true)).transition(.opacity)
            }
        }
        // Not around the page: in an animated change SwiftUI scrolls it to where it last went by itself.
        .animation(.easeOut(duration: Motion.duration(Motion.fast)), value: isShown)
    }
}
