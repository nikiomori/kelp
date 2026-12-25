import AppKit
import Core
import DesignKit

/// The profiles' marks under the sidebar's list, as Arc has its spaces: in Settings › Profiles' order, the default
/// first, then the shown profile's name, and at the row's end "+" for Settings › Profiles, over the "+" of the blocks
/// below. A mark is the profile's icon or initials with no plate, as the inspector's icons are: the shown one in its
/// colour with a line of that colour under it (`CapsuleStack`), the others grey until the pointer is on them. On a
/// switch the line glides to the next mark, taking its colour, as the list slides, so nothing moves under the pointer.
/// When a chat of a profile that isn't shown asks, failed or finished and wasn't looked at, the profile's icon is in
/// full ink with the state's mark on its corner, as a chat's logo has it (`ProfileNews`). Resting the pointer on an
/// icon shows the profile's chats (`ProfileCard`). A click lists that profile's projects. It's there only with two
/// profiles or more.
@MainActor
final class ProfileRow: NSView {
    let app: AppModel
    /// The marks, with the line under the shown one.
    let capsule = CapsuleStack()
    /// The shown profile's name: cut short first in a narrow sidebar, and left out when not a letter of it fits.
    let name = NSTextField(labelWithString: "")
    /// Opens Settings › Profiles.
    let add: IconButton
    /// The chats of the profile under the pointer.
    let card: ProfileCard
    /// What each profile that isn't shown has for you; one with no chats at work or waiting isn't there.
    private var news: [String: ProfileNews.Mark] = [:]
    /// What the row follows of the sessions: the news, and the chats on the card while it's up.
    private struct Seen: Equatable { let news: [String: ProfileNews.Mark], card: [Session] }
    private var keyWatch: [NSObjectProtocol] = []

    init(app: AppModel) {
        self.app = app
        card = ProfileCard(app: app)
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
        // Only what the row shows, and the chats on the card while it's up: an agent's step or title changes a few
        // times a second while it works.
        track(owner: self) { [weak self, app] () -> Seen in
            let all = ProfileNews.all(app)
            return Seen(news: all.mapValues(\.mark), card: self?.card.listed(all) ?? [])
        } changed: { [weak self] seen in
            self?.tell(seen.news)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Where the marks end, and the shown profile's name comes.
    var marksEnd: CGFloat { capsule.frame.maxX + Metrics.iconGap }
    /// The marks' buttons, in the profiles' order.
    private(set) var avatars: [IconButton] = []
    /// The state's mark on each button's icon.
    private(set) var marks: [StatusMark] = []
    /// Whether the window is in front. Behind another, the line goes faint, as the list's line under a row does.
    private var front: Bool { window?.isKeyWindow ?? true }

    private func show() {
        isHidden = !app.arrangement.showsProfiles
        capsule.arrangedSubviews.forEach { $0.removeFromSuperview() }
        avatars = []
        marks = []
        card.close()
        guard app.arrangement.showsProfiles else { return }
        for profile in app.arrangement.profiles {
            let avatar = IconButton(profile.glyph, tip: profile.title) { [weak self, app] in
                self?.card.close()
                app.arrangement.showProfile(profile.id)
            }
            avatar.bare = true   // no plate: under the pointer a grey mark takes its colour
            avatar.setAccessibilityRole(.radioButton)
            avatar.onHover = { [weak self, weak avatar] on in
                guard let self, let avatar, !on || news[profile.id] != nil else { return }
                card.hover(on, avatar, profile.id)
            }
            avatars.append(avatar)
            capsule.addArrangedSubview(avatar)
            marks.append(corner(of: avatar))
        }
        name.font = .ui(TextSize.body)
        mark()
    }

    /// The mark on the corner of a 16 pt icon in the middle of `avatar`, past the corner by a quarter of itself, as on
    /// a chat's logo.
    private func corner(of avatar: IconButton) -> StatusMark {
        let mark = StatusMark(.corner)
        mark.announces = false   // the button's label says it
        avatar.addSubview(mark)
        let place = Self.cornerPlace
        NSLayoutConstraint.activate([
            mark.leadingAnchor.constraint(equalTo: avatar.leadingAnchor, constant: place.minX),
            mark.bottomAnchor.constraint(equalTo: avatar.bottomAnchor, constant: -place.minY)
        ])
        return mark
    }
    /// Where the mark stands in the button, from its bottom left.
    private static var cornerPlace: NSRect {
        let side = TextSize.of(Metrics.markCorner), icon = Metrics.iconSlot, edge = (Metrics.iconButton - icon) / 2
        return NSRect(x: edge + icon - side * 3 / 4, y: edge - side / 4, width: side, height: side)
    }

    /// Shows what the profiles have for you now. An icon changes over a moment, as its mark does.
    private func tell(_ now: [String: ProfileNews.Mark]) {
        let old = news
        news = now
        card.refresh()
        for (avatar, profile) in zip(avatars, app.arrangement.profiles) where old[profile.id] != now[profile.id] {
            if window != nil { avatar.crossfade(Motion.base) }
        }
        paint()
    }

    /// The shown profile, whose mark has the line.
    private var shown: Profile? { app.arrangement.profiles.first { $0.id == app.arrangement.shownProfile } }

    /// The marks and the line, for whether the window is in front: the shown mark and the line in its colour, the
    /// others grey, or in full ink with a state's mark when they have news; behind another window the line faint.
    private func paint() {
        for ((avatar, mark), profile) in zip(zip(avatars, marks), app.arrangement.profiles) {
            let has = news[profile.id], status = has?.status
            mark.limited = has?.limited == true
            mark.status = status
            avatar.image =
                status == nil ? profile.glyph : profile.glyph(in: Metrics.iconButton, around: Self.cornerPlace)
            let quiet = status == nil ? NSColor.secondaryLabelColor : .labelColor
            avatar.tints = (rest: profile.id == shown?.id ? profile.hue.color : quiet, hover: profile.hue.color)
            avatar.toolTip = has == nil ? profile.title : nil   // the card says the name, and more
            avatar.setAccessibilityLabel([profile.title, status?.words].compactMap { $0 }.joined(separator: ", "))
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
