import AppKit
import Core
import DesignKit

/// The profiles' avatars under the sidebar's list, as Arc has its spaces: in Settings › Profiles' order, the default
/// first, in one capsule like a segmented control's track; then the shown profile's name, and at the row's end "+"
/// for Settings › Profiles, over the "+" of the blocks below. An avatar is the profile's icon or initials in its
/// colour; the shown one stands on a plate of that colour with its icon white, so which profile the list shows reads
/// at a glance. The plate glides alone on a switch, taking the next one's colour, as the list slides, so nothing
/// moves under the pointer. A click lists that profile's projects. It's there only with two profiles or more.
@MainActor
final class ProfileRow: NSView {
    let app: AppModel
    /// The track the avatars sit in.
    let capsule = LaidOutStack()
    /// The shown profile's name: cut short first in a narrow sidebar, and left out when not a letter of it fits.
    let name = NSTextField(labelWithString: "")
    /// Opens Settings › Profiles.
    let add: IconButton
    private var keyWatch: [NSObjectProtocol] = []

    init(app: AppModel) {
        self.app = app
        add = IconButton(.symbol("plus"), tip: String(localized: "New Profile")) {
            SettingsWindow.show(app, section: "profiles")
        }
        super.init(frame: .zero)
        capsule.laidOut = { [weak self] in self?.placePlate() }   // once the avatars stand where they go
        capsule.orientation = .horizontal
        capsule.spacing = Metrics.iconGap
        capsule.edgeInsets = NSEdgeInsets(
            top: Metrics.iconGap, left: Metrics.iconGap, bottom: Metrics.iconGap, right: Metrics.iconGap)
        capsule.wantsLayer = true
        plate.zPosition = -1   // under the avatars, over the track
        capsule.layer?.addSublayer(plate)
        name.textColor = .secondaryLabelColor
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        add.size = .row   // the size of the "+" of the blocks under it
        add.linesUpDrawn = true   // its glyph, not its square, ends where theirs does
        for part in [capsule, name, add] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
        }
        // The capsule starts where the list's cards do, one step under the last card (half a step is the card's own)
        // and one over the line that starts the blocks under it; the name a wide gap after it. The "+" ends a wide gap
        // in from the edge, as each block's "+" does, so they stand in one column.
        let edge = SidebarRowView.band(.zero, SidebarRowView.cardBand).origin.x, step = SidebarRowView.step
        NSLayoutConstraint.activate([
            capsule.leadingAnchor.constraint(equalTo: leadingAnchor, constant: edge),
            capsule.topAnchor.constraint(equalTo: topAnchor, constant: step / 2),
            capsule.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -step),
            name.leadingAnchor.constraint(equalTo: capsule.trailingAnchor, constant: Metrics.gapWide),
            name.centerYAnchor.constraint(equalTo: capsule.centerYAnchor),
            name.trailingAnchor.constraint(lessThanOrEqualTo: add.leadingAnchor, constant: -Metrics.gap),
            add.centerYAnchor.constraint(equalTo: capsule.centerYAnchor),
            add.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.gapWide)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Profiles"))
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
        track(owner: self, now: false) { [app] in
            app.themes.chromeText
        } changed: { [weak self] _ in
            self?.show()   // the name and the initials are words: they grow with Text size
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The avatar buttons, in the profiles' order.
    private(set) var avatars: [IconButton] = []
    /// The plate behind the shown profile's avatar, in its colour: one layer in the capsule, so a switch moves it
    /// rather than drawing it again.
    let plate = CALayer()
    /// The profile the plate marks. A layout before `mark` keeps it there, so the plate glides from it.
    private var marked = ""
    /// Whether the window is in front. Behind another, the plate goes grey, as the list's chosen row does.
    private var front: Bool { window?.isKeyWindow ?? true }

    private func show() {
        isHidden = !app.arrangement.showsProfiles
        capsule.arrangedSubviews.forEach { $0.removeFromSuperview() }
        avatars = []
        guard app.arrangement.showsProfiles else { return }
        let app = app
        for profile in app.arrangement.profiles {
            let avatar = IconButton(profile.glyph, tip: profile.title) {
                app.arrangement.showProfile(profile.id)
            }
            avatar.radius = nil   // round under the pointer, as its plate is
            avatar.setAccessibilityRole(.radioButton)
            avatars.append(avatar)
            capsule.addArrangedSubview(avatar)
        }
        name.font = .ui(TextSize.body)
        mark(gliding: false)
    }

    /// The profile the plate marks.
    private var shown: Profile? { app.arrangement.profiles.first { $0.id == marked } }

    /// The track, the plate and the avatars' icons, drawn for the appearance and for whether the window is in front:
    /// each icon in its profile's colour, the shown one white on a plate of its colour, or in its colour on grey behind
    /// another window.
    private func paint() {
        let lit = front ? shown : nil
        effectiveAppearance.performAsCurrentDrawingAppearance {
            capsule.layer?.backgroundColor = NSColor.fillHover.cgColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)   // a switch blends it (`mark`); the rest changes at once
            // Its darker shade in light and dark alike, under which a white icon reads.
            plate.backgroundColor = (lit?.hue.ink(false) ?? NSColor.fillSelected).cgColor
            CATransaction.commit()
        }
        for (avatar, profile) in zip(avatars, app.arrangement.profiles) {
            avatar.contentTintColor = profile.id == lit?.id ? .white : profile.hue.color
        }
    }

    /// Marks the shown profile: the plate glides there from the one before over the list's slide, blending into its
    /// colour, as the two icons and the name fade to what they show next.
    private func mark(gliding: Bool = true) {
        let now = app.arrangement.shownProfile
        for (avatar, profile) in zip(avatars, app.arrangement.profiles) {
            avatar.setAccessibilityValue(profile.id == now)
        }
        let from = plate.presentation()?.position ?? plate.position, had = !plate.isHidden
        let fromColor = plate.presentation()?.backgroundColor ?? plate.backgroundColor
        marked = now
        layoutSubtreeIfNeeded()
        placePlate()
        let glides = gliding && had && !plate.isHidden && !Motion.reduced && window != nil
        if glides { (avatars + [name]).forEach { $0.crossfade(Motion.base) } }
        name.stringValue = shown?.title ?? ""
        paint()
        guard glides else { return }
        for (key, value) in [("position", NSValue(point: from)), ("backgroundColor", fromColor as Any)] {
            let glide = CABasicAnimation(keyPath: key)
            glide.fromValue = value
            glide.duration = Motion.base
            glide.timingFunction = Motion.soft
            plate.add(glide, forKey: key == "position" ? "glide" : "blend")
        }
    }

    /// Puts the plate behind the avatar of the profile it marks, at once, and rounds the track.
    private func placePlate() {
        let avatar = zip(avatars, app.arrangement.profiles).first { $0.1.id == marked }?.0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        capsule.layer?.cornerRadius = capsule.bounds.height / 2
        plate.isHidden = avatar == nil
        if let avatar {
            plate.frame = capsule.convert(avatar.bounds, from: avatar)
            plate.cornerRadius = plate.bounds.height / 2
        }
        CATransaction.commit()
    }

    /// A name cut to less than its first letter and "…" says nothing: none, rather than a dot.
    override func layout() {
        super.layout()
        let least = NSAttributedString(
            string: "\(name.stringValue.prefix(1))…", attributes: [.font: name.font ?? .ui(TextSize.body)])
        name.isHidden = name.frame.width < least.size().width
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()   // the track, the plate and the icons' colours are drawn for the appearance
    }

    /// The plate goes grey while another window is in front, as the list's chosen row does.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        keyWatch.forEach(NotificationCenter.default.removeObserver)
        keyWatch = []
        guard let window else { return }
        keyWatch = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.paint() }   // queue: .main
            }
        }
        paint()
    }
}

/// A stack that says when it has laid its views out.
final class LaidOutStack: NSStackView {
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
        track(owner: self) { [app] in
            app.arrangement.showsProfiles
        } changed: { [weak self] in
            self?.outline.endsAtLastRow = $0   // the profiles' row keeps the room under the list
        }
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
