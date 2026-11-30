import AppKit

/// An option named in a character or two ("Aa", ".*"), on as an icon button that toggles is (`IconButton.isOn`): on
/// the chosen grey with its words in the label's colour: a search's options.
public final class TextToggle: PointerButton {
    public var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            onPlate = isOn
            contentTintColor = .controlLabel(on: isOn)
            setAccessibilityValue(isOn)   // VoiceOver hears on or off, not only the fill
            crossfade()
        }
    }

    public init(_ title: String, tip: String, action: @escaping () -> Void) {
        super.init(frame: .zero)
        self.title = title
        font = .uiMono(TextSize.caption)
        contentTintColor = .controlLabel(on: false)
        toolTip = tip
        setAccessibilityLabel(tip)
        setAccessibilityRole(.checkBox)
        setAccessibilityValue(false)
        onClick = action
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        widthAnchor.constraint(equalToConstant: Metrics.iconButton).isActive = true
        heightAnchor.constraint(equalToConstant: Metrics.iconButton).isActive = true
    }
    required public init?(coder: NSCoder) { fatalError("not from a nib") }
}
