import DesignKit
import SwiftUI

/// A row's words, and at its end what goes with them: its buttons, a mark. Where that would leave long words less than
/// `Metrics.wordsRoom`, it stands under them.
struct WordsRow<Words: View, End: View>: View {
    var gap = Metrics.gapWide, under = HorizontalAlignment.trailing
    @ViewBuilder let words: Words
    @ViewBuilder let end: End

    var body: some View {
        ViewThatFits(in: .horizontal) {
            beside(words.fixedSize().frame(maxWidth: .infinity, alignment: .leading))
            beside(words.frame(idealWidth: TextSize.of(Metrics.wordsRoom), maxWidth: .infinity, alignment: .leading))
            VStack(alignment: .leading, spacing: gap) {
                words
                end.frame(maxWidth: .infinity, alignment: Alignment(horizontal: under, vertical: .center))
            }
        }
    }
    private func beside(_ words: some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
            words
            end
        }
    }
}

/// Buttons side by side, or one under another where their line is too short, so no word is cut.
struct ButtonsRow<Buttons: View>: View {
    var under = HorizontalAlignment.trailing
    @ViewBuilder let buttons: Buttons

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Metrics.gapWide) { whole }
            VStack(alignment: under, spacing: Metrics.gap) { whole }
        }
    }
    private var whole: some View { Group { buttons }.fixedSize() }
}
