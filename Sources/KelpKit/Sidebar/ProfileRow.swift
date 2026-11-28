import AppKit
import Core
import DesignKit

/// The profiles' avatars at the foot of the sidebar's list, as Arc has its spaces: in Settings › Profiles' order, the
/// default first, then "+" for Settings › Profiles. The ring marks the profile the list shows, and moves alone on a
/// switch, so nothing moves under the pointer. A click lists that profile's projects. It's there only with two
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
            Values(app.arrangement.profiles, app.arrangement.shownProfile)
        } changed: { [weak self] _ in
            self?.show()
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The avatar buttons, in the profiles' order.
    private(set) var avatars: [IconButton] = []

    private func show() {
        isHidden = !app.arrangement.showsProfiles
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        avatars = []
        guard app.arrangement.showsProfiles else { return }
        let app = app, shown = app.arrangement.shownProfile, all = app.arrangement.profiles
        for profile in all {
            let avatar = IconButton(profile.avatar.resized(Metrics.appIcon), tip: profile.title) {
                app.arrangement.showProfile(profile.id)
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

extension SidebarController {
    /// Lists another profile's projects when the sidebar's profile changes (an avatar, a swipe, opening a project of
    /// another profile), the list sliding in from the side it went to. A two-finger swipe across the list goes to the
    /// next profile or the one before.
    func followProfile() {
        scroll.swiped = { [weak self] step in self?.app.arrangement.stepProfile(step) }
        listsProfile = app.arrangement.shownProfile
        track(owner: self, now: false) { [app] in
            app.arrangement.shownProfile
        } changed: { [weak self] now in
            guard let self else { return }
            let ids = app.arrangement.profiles.map(\.id)
            // The profile read back as Kelp connects comes in place, with nothing to follow.
            if app.connected {
                scroll.slide(forward: (ids.firstIndex(of: now) ?? 0) > (ids.firstIndex(of: listsProfile) ?? 0))
            }
            listsProfile = now
            refresh()
        }
    }
}
