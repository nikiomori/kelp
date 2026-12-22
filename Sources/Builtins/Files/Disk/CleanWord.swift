import AppKit
import DesignKit
import SwiftUI

/// What the footer says of cleaning, at its right end.
struct CleanWord: Equatable {
    enum State { case none, ready, working, done, news }
    var state = State.none, words = ""
}

/// The footer's word. Ready, it is a button with a dotted line that fills in under the pointer. A new state is written
/// in from the left, and the old ink runs out ahead of the pen, as in a chat's name in the sidebar.
struct CleanWordView: View {
    let word: CleanWord, help: String
    let clean: () -> Void
    @Binding var hovering: Bool
    /// The word before this one, which runs out, and how many were written, which moves the pen.
    @State private var was = CleanWord()
    @State private var turn = 0.0
    @State private var written = 0.0

    var body: some View {
        Button(action: clean) {
            if Motion.reduced {
                InkedWord(word: word, hovering: hovering)
            } else {
                WrittenWord(
                    old: InkedWord(word: was, hovering: false), new: InkedWord(word: word, hovering: hovering),
                    turn: turn, written: written)
            }
        }
        .buttonStyle(WordPress(hovering: $hovering))
        .help(help)
        .allowsHitTesting(word.state == .ready)   // else a click is the footer's
        .accessibilityHidden(word.state == .none)
        .accessibilityRemoveTraits(word.state == .ready ? [] : .isButton)
        .accessibilityLabel(Text(verbatim: word.words))
        .onChange(of: word) { old, new in
            guard old.state != new.state else { return }
            hovering = hovering && new.state == .ready
            (was, turn) = (old, turn + 1)
            withAnimation(.linear(duration: WrittenWord.lasts)) { written = turn }
        }
    }
}

/// The new word left of the pen and the old one right of it, while the pen crosses. It goes on `Motion.soft` in
/// `Motion.appear`, then fades in `Motion.fast`.
private struct WrittenWord: View, Animatable {
    static let lasts = Motion.appear + Motion.fast
    private static let soft = UnitCurve.bezier(
        startControlPoint: UnitPoint(x: 0.25, y: 0.8), endControlPoint: UnitPoint(x: 0.25, y: 1))
    let old: InkedWord, new: InkedWord
    /// The stroke this is, counted from 1, and how many are written. A stroke is under way while `written` is behind.
    let turn: Double
    var written: Double
    nonisolated var animatableData: Double {
        get { written }
        set { written = newValue }
    }

    var body: some View {
        let time = min(max(written - turn + 1, 0), 1) * Self.lasts
        let at = Self.soft.value(at: min(time / Motion.appear, 1))
        ZStack(alignment: .trailing) {
            old
            new
        }
        .hidden()
        .overlay {
            GeometryReader { room in
                let width = room.size.width, x = width * at
                ZStack {
                    if at < 1 { old.part(of: width, from: x, to: width) }
                    new.part(of: width, from: 0, to: x)
                    if time < Self.lasts {
                        Rectangle().fill(.primary).frame(width: Metrics.underline)
                            .shadow(color: .primary, radius: Metrics.gapTight)
                            .opacity(min(1, (Self.lasts - time) / Motion.fast))
                            .position(x: x, y: room.size.height / 2)
                    }
                }
            }
        }
    }
}

/// A word in the ink of its state.
private struct InkedWord: View {
    let word: CleanWord, hovering: Bool

    var body: some View {
        let text = Text(verbatim: word.words).font(.ui(TextSize.caption, weight: .medium)).monospacedDigit()
            .foregroundStyle(Color(nsColor: .labelColor)).lineLimit(1).fixedSize()
        switch word.state {
        case .working: text.modifier(WorkingLight())
        case .ready: text.overlay(alignment: .bottom) { line }
        case .none, .done, .news: text
        }
    }

    /// The word at the right end of a room `width` wide, only what of it is between `from` and `to`.
    func part(of width: CGFloat, from: CGFloat, to: CGFloat) -> some View {
        frame(width: width, alignment: .trailing)
            .mask(alignment: .leading) {
                Rectangle().padding(.vertical, -Metrics.lineGap).frame(width: max(0, to - from)).offset(x: from)
            }
    }

    private var line: some View {
        ZStack(alignment: .leading) {
            Line().stroke(
                .primary.opacity(InkShade.other.rawValue),
                style: StrokeStyle(lineWidth: Metrics.hairline, dash: [Metrics.hairline, Metrics.hairline]))
            Rectangle().fill(.primary).scaleEffect(x: hovering ? 1 : 0, anchor: .leading)
                .animation(Motion.reduced ? nil : .easeOut(duration: Motion.appear), value: hovering)
        }
        .frame(height: Metrics.hairline).offset(y: Metrics.hairline)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path {
                $0.move(to: CGPoint(x: rect.minX, y: rect.midY))
                $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
        }
    }
}

/// The light that crosses a word while its work goes on, as `NSTextField.shimmer` lays it over a working chat's name.
private struct WorkingLight: ViewModifier {
    func body(content: Content) -> some View {
        if Motion.reduced {
            content.opacity(InkShade.shimmer.rawValue)
        } else {
            content.mask {
                TimelineView(.animation) { _ in
                    let at = (CACurrentMediaTime() - Motion.beat(Motion.shimmer)) / Motion.shimmer * 1.7 - 0.35
                    let rest = Color.black.opacity(InkShade.shimmer.rawValue)
                    LinearGradient(
                        colors: [rest, .black, rest], startPoint: UnitPoint(x: at - 0.18, y: 0.5),
                        endPoint: UnitPoint(x: at + 0.18, y: 0.5))
                }
            }
        }
    }
}

/// The word's press: it dips, with no plate.
private struct WordPress: ButtonStyle {
    @Binding var hovering: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.vertical, Metrics.gapTight).contentShape(Rectangle())
            .pressDip(configuration.isPressed)
            .onHover { hovering = $0 }
            .padding(.vertical, -Metrics.gapTight)
    }
}
