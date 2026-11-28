import AppKit
import Core
import DesignKit

/// The profiles' avatars at the foot of the sidebar's list, as Arc has its spaces: the profile the list shows, ringed,
/// then the others, then "+" for Settings › Profiles. A click lists that profile's projects. It's there only with two
/// profiles or more.
@MainActor
final class ProfileRow: NSView {
    let app: AppModel
    private let stack = NSStackView()

    init(app: AppModel) {
        self.app = app
        super.init(frame: .zero)
        stack.orientation = .horizontal
        stack.spacing = Metrics.iconGap
        stack.edgeInsets = NSEdgeInsets(top: Metrics.gapTight, left: Metrics.inset, bottom: Metrics.gapTight, right: 0)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Profiles"))
        track(owner: self) { [app] in
            Values(app.kelpProfiles, app.shownProfile)
        } changed: { [weak self] _ in
            self?.show()
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The avatar buttons, the shown profile's first.
    private(set) var avatars: [IconButton] = []

    private func show() {
        isHidden = !app.showsProfiles
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        avatars = []
        guard app.showsProfiles else { return }
        let app = app, shown = app.shownProfile, all = app.kelpProfiles
        for profile in all.filter({ $0.id == shown }) + all.filter({ $0.id != shown }) {
            let avatar = IconButton(profile.avatar.resized(Metrics.appIcon), tip: profile.title) {
                app.showProfile(profile.id)
            }
            avatar.setAccessibilityRole(.radioButton)
            avatar.setAccessibilityValue(profile.id == shown)
            if profile.id == shown { ring(avatar) }
            avatars.append(avatar)
            stack.addArrangedSubview(avatar)
        }
        let add = IconButton(.symbol("plus"), tip: String(localized: "New Profile")) {
            SettingsWindow.show(app, section: "profiles")
        }
        stack.addArrangedSubview(add)
    }

    /// The ring round the shown profile's avatar, in the accent colour, as a selection ring is drawn.
    private func ring(_ avatar: IconButton) {
        avatar.wantsLayer = true
        avatar.layer?.borderWidth = Metrics.strokeBold
        avatar.layer?.cornerRadius = Metrics.radiusSM
        effectiveAppearance.performAsCurrentDrawingAppearance {
            avatar.layer?.borderColor = NSColor.controlAccentColor.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        show()   // the avatars' tints and the ring are drawn for the appearance
    }
}
