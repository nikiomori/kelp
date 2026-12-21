import AppKit
import Core
import DesignKit

/// The profiles' marks under the sidebar's list, as Arc has its spaces: in Settings › Profiles' order, the default
/// first, then the shown profile's name, and at the row's end "+" for Settings › Profiles, over the "+" of the blocks
/// below. A mark is the profile's icon or initials with no plate, as the inspector's icons are: the shown one in its
/// colour with a line of that colour under it (`CapsuleStack`), the others grey until the pointer is on them. On a
/// switch the line glides to the next mark, taking its colour, as the list slides, so nothing moves under the pointer.
/// A click lists that profile's projects. It's there only with two profiles or more.
@MainActor
final class ProfileRow: NSView {
    let app: AppModel
    /// The marks, with the line under the shown one.
    let capsule = CapsuleStack()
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
        capsule.orientation = .horizontal
        capsule.spacing = Metrics.iconGap
        name.textColor = .labelColor
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        add.size = .row   // the size of the "+" of the blocks under it
        add.linesUpDrawn = true   // its glyph, not its square, ends where theirs does
        for part in [capsule, name, add] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
        }
        // The marks stand where the list's cards start, a gap in, one step under the last card (half a step is the
        // card's own) and one over the blocks under it; the name a wide gap after them. The "+"
        // ends a wide gap in from the edge, as each block's "+" does, so they stand in one column.
        let edge = SidebarRowView.band(.zero, SidebarRowView.cardBand).origin.x, step = SidebarRowView.step
        NSLayoutConstraint.activate([
            capsule.leadingAnchor.constraint(equalTo: leadingAnchor, constant: edge + Metrics.iconGap),
            capsule.topAnchor.constraint(equalTo: topAnchor, constant: step / 2 + Metrics.iconGap),
            capsule.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -step - Metrics.iconGap),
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

    /// The marks' buttons, in the profiles' order.
    private(set) var avatars: [IconButton] = []
    /// Whether the window is in front. Behind another, the line goes faint, as the list's line under a row does.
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
            avatar.bare = true   // no plate: under the pointer a grey mark takes its colour
            avatar.setAccessibilityRole(.radioButton)
            avatars.append(avatar)
            capsule.addArrangedSubview(avatar)
        }
        name.font = .ui(TextSize.body)
        mark()
    }

    /// The shown profile, whose mark has the line.
    private var shown: Profile? { app.arrangement.profiles.first { $0.id == app.arrangement.shownProfile } }

    /// The marks and the line, for whether the window is in front: the shown mark and the line in its colour, the
    /// others grey; behind another window the line faint.
    private func paint() {
        for (avatar, profile) in zip(avatars, app.arrangement.profiles) {
            let rest = profile.id == shown?.id ? profile.hue.color : .secondaryLabelColor
            avatar.tints = (rest: rest, hover: profile.hue.color)
        }
        let color = shown?.hue.color ?? .labelColor
        capsule.lineColor = front ? color : color.ink(.faint)
    }

    /// Marks the shown profile: the line glides to its mark from the one before (`CapsuleStack`), taking its colour,
    /// as the name fades to the next.
    private func mark() {
        let now = app.arrangement.shownProfile
        for (avatar, profile) in zip(avatars, app.arrangement.profiles) {
            avatar.setAccessibilityValue(profile.id == now)
        }
        let next = zip(avatars, app.arrangement.profiles).first { $0.1.id == now }?.0
        let moves = window != nil && capsule.chosen != nil && next !== capsule.chosen
        if moves, !Motion.reduced { name.crossfade(Motion.base) }
        name.stringValue = shown?.title ?? ""
        paint()
        capsule.chosen = next
    }

    /// A name cut to less than its first letter and "…" says nothing: none, rather than a dot.
    override func layout() {
        super.layout()
        let least = NSAttributedString(
            string: "\(name.stringValue.prefix(1))…", attributes: [.font: name.font ?? .ui(TextSize.body)])
        name.isHidden = name.frame.width < least.size().width
    }

    /// The line goes faint while another window is in front, as the list's line under a row does.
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

extension SidebarController {
    /// Lists another profile's projects when the sidebar's profile changes (an avatar, a swipe, opening a project of
    /// another profile), the list sliding in from the side it went to. A two-finger swipe across the list goes to the
    /// next profile or the one before.
    func followProfile() {
        // Chats is every profile's: it stays where it is, and only its bubble follows the projects' chats.
        guard !holdsChats else {
            track(owner: self, now: false) { [app] in
                app.arrangement.shownProfile
            } changed: { [weak self] _ in
                self?.updateVisibleCells()
            }
            return
        }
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
