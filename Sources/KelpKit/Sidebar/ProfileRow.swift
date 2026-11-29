import AppKit
import Core
import DesignKit

/// The profiles' avatars at the foot of the sidebar's list, as Arc has its spaces: in Settings › Profiles' order, the
/// default first, then "+" for Settings › Profiles. The ring marks the profile the list shows and glides alone on a
/// switch, as the list slides, so nothing moves under the pointer. A click lists that profile's projects. It's there
/// only with two profiles or more.
@MainActor
final class ProfileRow: NSView {
    let app: AppModel
    private let stack = LaidOutStack()

    init(app: AppModel) {
        self.app = app
        super.init(frame: .zero)
        stack.laidOut = { [weak self] in self?.placeRing() }   // once the avatars stand where they go
        stack.orientation = .horizontal
        stack.spacing = Metrics.iconGap
        // The avatars' art starts where the projects' icons do, past the margin an icon button keeps round its art,
        // and the row ends as far over the window's edge as the editor area's card.
        let art = SidebarOutline.lead + SidebarCell.lead - (Metrics.iconButton - Metrics.appIcon) / 2
        stack.edgeInsets = NSEdgeInsets(top: Metrics.gapTight, left: art, bottom: Card.gap, right: 0)
        stack.setHuggingPriority(.required, for: .vertical)   // the insets hold, rather than the avatars centring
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
        wantsLayer = true
        ring.borderWidth = Metrics.strokeBold
        ring.cornerRadius = Metrics.radiusSM
        ring.zPosition = 1   // over the avatars
        layer?.addSublayer(ring)
        track(owner: self) { [app] in
            app.arrangement.profiles
        } changed: { [weak self] _ in
            self?.show()
        }
        track(owner: self, now: false) { [app] in
            app.arrangement.shownProfile
        } changed: { [weak self] _ in
            self?.mark()
        }
        // The accent colour chosen in System Settings changes no appearance: the ring follows it here.
        NotificationCenter.default.addObserver(
            self, selector: #selector(paintRing), name: NSColor.systemColorsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The avatar buttons, in the profiles' order.
    private(set) var avatars: [IconButton] = []
    /// The ring round the shown profile's avatar, in the accent colour, as a selection ring is drawn: one layer over
    /// the row, so a switch moves it rather than drawing it again.
    let ring = CALayer()
    /// The profile the ring marks. A layout before `mark` keeps it there, so the ring glides from it.
    private var ringed = ""

    private func show() {
        isHidden = !app.arrangement.showsProfiles
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        avatars = []
        guard app.arrangement.showsProfiles else { return }
        let app = app
        for profile in app.arrangement.profiles {
            let avatar = IconButton(profile.avatar.resized(Metrics.appIcon), tip: profile.title) {
                app.arrangement.showProfile(profile.id)
            }
            avatar.setAccessibilityRole(.radioButton)
            avatars.append(avatar)
            stack.addArrangedSubview(avatar)
        }
        let add = IconButton(.symbol("plus"), tip: String(localized: "New Profile")) {
            SettingsWindow.show(app, section: "profiles")
        }
        stack.addArrangedSubview(add)
        paintRing()
        mark(gliding: false)
    }

    @objc private func paintRing() {
        effectiveAppearance.performAsCurrentDrawingAppearance { ring.borderColor = NSColor.controlAccentColor.cgColor }
    }

    /// Marks the shown profile's avatar, the ring gliding there from the one before over the list's slide.
    private func mark(gliding: Bool = true) {
        let shown = app.arrangement.shownProfile
        for (avatar, profile) in zip(avatars, app.arrangement.profiles) {
            avatar.setAccessibilityValue(profile.id == shown)
        }
        let from = ring.presentation()?.position ?? ring.position, had = !ring.isHidden
        ringed = shown
        layoutSubtreeIfNeeded()
        placeRing()
        guard gliding, had, !ring.isHidden, !Motion.reduced, window != nil else { return }
        let glide = CABasicAnimation(keyPath: "position")
        glide.fromValue = NSValue(point: from)
        glide.duration = Motion.base
        glide.timingFunction = Motion.soft
        ring.add(glide, forKey: "glide")
    }

    /// Puts the ring round the avatar of the profile it marks, at once.
    private func placeRing() {
        let avatar = zip(avatars, app.arrangement.profiles).first { $0.1.id == ringed }?.0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.isHidden = avatar == nil
        if let avatar { ring.frame = convert(avatar.bounds, from: avatar) }
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        show()   // the avatars' tints and the ring's colour are drawn for the appearance
    }
}

/// A stack that says when it has laid its views out.
private final class LaidOutStack: NSStackView {
    var laidOut: () -> Void = {}
    override func layout() {
        super.layout()
        laidOut()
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
            refresh(moving: false)   // the list slides whole: its rows don't fade or move inside it
        }
    }
}
