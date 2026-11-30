import AppKit
import SwiftUI

/// A file's git letter (M, A, D…) beside its name, as Files, Source Control and the diff draw it: micro bold, in its
/// letter's colour (`NSColor.gitLetter`), in a 12 pt column, so the names after it line up whatever the letter.
/// VoiceOver hears its word ("Modified"), because it reads a bare "M" as a letter.
@MainActor
public final class GitLetter: NSTextField {
    public var letter: String {
        get { stringValue }
        set {
            stringValue = newValue
            textColor = .gitLetter(newValue)
            setAccessibilityLabel(gitLetterWord(newValue))
        }
    }
    /// A label's field, made here rather than by `init(labelWithString:)`: with only a convenience init, the part
    /// inherited `init()`, and `GitLetter()` made a bezeled, editable field.
    public init(_ letter: String = "") {
        super.init(frame: .zero)
        isBezeled = false
        drawsBackground = false
        isEditable = false
        isSelectable = false
        font = .ui(TextSize.micro, weight: .bold)
        alignment = .center
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: Metrics.letterColumn).isActive = true
        self.letter = letter
    }
    public required init?(coder: NSCoder) { fatalError() }
}

/// The dot that says something changed (a folder holding changed files, a page not seen yet): 6 pt, growing with Text
/// size, in `color`. Words or a label beside it say what it means, so VoiceOver skips it. SwiftUI's is `DotIcon`.
@MainActor
public final class Dot: NSView {
    public var color: NSColor { didSet { needsDisplay = true } }
    public init(_ color: NSColor = .secondaryLabelColor) {
        self.color = color
        super.init(frame: .zero)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
    }
    required init?(coder: NSCoder) { fatalError() }
    override public var intrinsicContentSize: NSSize {
        NSSize(width: TextSize.of(Metrics.dot), height: TextSize.of(Metrics.dot))
    }
    /// Drawn here, so the colour follows the appearance as text colours do.
    override public func draw(_ dirtyRect: NSRect) {
        let side = TextSize.of(Metrics.dot)
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side))
            .fill()
    }
}

/// `Dot` in SwiftUI.
public struct DotIcon: View {
    private let color: Color
    public init(_ color: Color = .secondary) { self.color = color }
    public var body: some View {
        let side = TextSize.of(Metrics.dot)
        Circle().fill(color).frame(width: side, height: side).accessibilityHidden(true)
    }
}
