import AppKit
import Core
import DesignKit

/// The profiles' avatars under the sidebar's list, as Arc has its spaces: round, in Settings › Profiles' order, the
/// default first, in one capsule like a segmented control's track, then "+" for Settings › Profiles. A raised plate
/// marks the profile the list shows and glides alone on a switch, as the list slides, so nothing moves under the
/// pointer. A click lists that profile's projects. It's there only with two profiles or more.
@MainActor
final class ProfileRow: NSView {
    let app: AppModel
    private let stack = NSStackView()
    /// The track the avatars sit in.
    let capsule = LaidOutStack()
    private var keyWatch: [NSObjectProtocol] = []

    init(app: AppModel) {
        self.app = app
        super.init(frame: .zero)
        capsule.laidOut = { [weak self] in self?.placePlate() }   // once the avatars stand where they go
        capsule.orientation = .horizontal
        capsule.spacing = Metrics.iconGap
        capsule.edgeInsets = NSEdgeInsets(
            top: Metrics.iconGap, left: Metrics.iconGap, bottom: Metrics.iconGap, right: Metrics.iconGap)
        capsule.wantsLayer = true
        plate.zPosition = -1   // under the avatars, over the track
        capsule.layer?.addSublayer(plate)
        stack.addArrangedSubview(capsule)
        stack.orientation = .horizontal
        stack.spacing = Metrics.iconGap
        // The capsule starts where the list's cards do, and keeps half a step above and below, as a card does.
        let edge = SidebarRowView.band(.zero, SidebarRowView.cardBand).origin.x, room = SidebarRowView.step / 2
        stack.edgeInsets = NSEdgeInsets(top: room, left: edge, bottom: room, right: 0)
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
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The avatar buttons, in the profiles' order.
    private(set) var avatars: [IconButton] = []
    /// The raised plate behind the shown profile's avatar, as a chosen segment's: one layer in the capsule, so a switch
    /// moves it rather than drawing it again.
    let plate = CALayer()
    /// The profile the plate marks. A layout before `mark` keeps it there, so the plate glides from it.
    private var marked = ""

    private func show() {
        isHidden = !app.arrangement.showsProfiles
        capsule.arrangedSubviews.forEach { $0.removeFromSuperview() }
        stack.arrangedSubviews.dropFirst().forEach { $0.removeFromSuperview() }
        avatars = []
        guard app.arrangement.showsProfiles else { return }
        let app = app
        for profile in app.arrangement.profiles {
            let avatar = IconButton(Self.round(profile.avatar.resized(Metrics.appIcon)), tip: profile.title) {
                app.arrangement.showProfile(profile.id)
            }
            avatar.radius = nil   // round under the pointer, as the avatar and its plate are
            avatar.setAccessibilityRole(.radioButton)
            avatars.append(avatar)
            capsule.addArrangedSubview(avatar)
        }
        let add = IconButton(.symbol("plus"), tip: String(localized: "New Profile")) {
            SettingsWindow.show(app, section: "profiles")
        }
        stack.addArrangedSubview(add)
        paint()
        mark(gliding: false)
    }

    /// `art` cut to a circle.
    static func round(_ art: NSImage) -> NSImage {
        let img = NSImage(size: art.size, flipped: false) { rect in
            NSBezierPath(ovalIn: rect).addClip()
            art.draw(in: rect)
            return true
        }
        img.cacheMode = .never   // the art is drawn again for each appearance
        img.accessibilityDescription = art.accessibilityDescription
        return img
    }

    /// The track and the plate, drawn for the appearance and for whether the window is in front.
    private func paint() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            capsule.layer?.backgroundColor = NSColor.fillHover.cgColor
            plate.paintRaisedPlate(in: self)
        }
    }

    /// Marks the shown profile's avatar, the plate gliding there from the one before over the list's slide.
    private func mark(gliding: Bool = true) {
        let shown = app.arrangement.shownProfile
        for (avatar, profile) in zip(avatars, app.arrangement.profiles) {
            avatar.setAccessibilityValue(profile.id == shown)
        }
        let from = plate.presentation()?.position ?? plate.position, had = !plate.isHidden
        marked = shown
        layoutSubtreeIfNeeded()
        placePlate()
        guard gliding, had, !plate.isHidden, !Motion.reduced, window != nil else { return }
        let glide = CABasicAnimation(keyPath: "position")
        glide.fromValue = NSValue(point: from)
        glide.duration = Motion.base
        glide.timingFunction = Motion.soft
        plate.add(glide, forKey: "glide")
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

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        show()   // the avatars' tints, the track and the plate are drawn for the appearance
    }

    /// The plate is quieter while another window is in front, as the list's chosen row is.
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
