// The pages of the chat in front, in a row under its tab. Beside a web page they show in the pages' half, and the tab
// strip is for the chats and the files.
import AppKit
import DesignKit

@MainActor
final class PagesRow: NSView {
    let strip = TabStrip()
    private lazy var shut = heightAnchor.constraint(equalToConstant: 0)

    override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
        strip.addsTabs = false
        strip.low = true
        show([], chosen: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The name and the strip come with the first page: most panes never have one.
    private func fill() {
        let name = NSTextField(labelWithString: String(localized: "Its pages"))
        name.font = .ui(TextSize.row)
        name.textColor = .secondaryLabelColor
        name.setContentCompressionResistancePriority(.required, for: .horizontal)
        for part in [name, strip] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
        }
        NSLayoutConstraint.activate([
            name.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.gapWide * 2),   // under its icon
            name.centerYAnchor.constraint(equalTo: strip.centerYAnchor),
            strip.leadingAnchor.constraint(equalTo: name.trailingAnchor),
            strip.trailingAnchor.constraint(equalTo: trailingAnchor), strip.topAnchor.constraint(equalTo: topAnchor),
            heightAnchor.constraint(equalTo: strip.heightAnchor).withPriority(999)
        ])
    }

    /// Without pages there is no row. `chosen` is the page that shows.
    func show(_ pages: [TabStrip.Item], chosen: String?) {
        if !pages.isEmpty, strip.superview == nil { fill() }
        isHidden = pages.isEmpty
        shut.isActive = pages.isEmpty
        strip.set(pages, selected: chosen)
    }
}
