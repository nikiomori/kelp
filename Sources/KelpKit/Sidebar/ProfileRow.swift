import AppKit
import Core
import DesignKit

/// The shown profile at the start of the sidebar's foot: its badge (its icon, white, on a round plate of its colour)
/// and its name in the list's grey. A click lists the profiles, the shown one checked, to show another's projects, and
/// New Profile…. It's there only with two profiles or more.
@MainActor
final class ProfileRow: NSView {
    let app: AppModel
    /// The round plate in the profile's colour, with its icon on it.
    let badge = NSView()
    let glyph = NSImageView()
    /// The shown profile's name, cut short first in a narrow sidebar.
    let name = NSTextField(labelWithString: "")

    init(app: AppModel) {
        self.app = app
        super.init(frame: .zero)
        badge.wantsLayer = true
        glyph.contentTintColor = .white
        glyph.symbolConfiguration = .chrome(Metrics.iconTiny)
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for part in [badge, glyph, name] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
        }
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: leadingAnchor),
            badge.centerYAnchor.constraint(equalTo: centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: Metrics.iconSlot),
            badge.heightAnchor.constraint(equalToConstant: Metrics.iconSlot),
            glyph.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            glyph.widthAnchor.constraint(equalToConstant: Metrics.iconSlot - Metrics.gap),
            glyph.heightAnchor.constraint(equalToConstant: Metrics.iconSlot - Metrics.gap),
            name.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: Metrics.gap),
            name.centerYAnchor.constraint(equalTo: centerYAnchor),
            name.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(greaterThanOrEqualTo: badge.heightAnchor)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.popUpButton)
        track(owner: self) { [app] in
            Values(app.arrangement.profiles, app.arrangement.shownProfile, SidebarInk.of(app))
        } changed: { [weak self] _ in
            self?.show()
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The profile on show.
    var shown: Profile? { app.arrangement.profiles.first { $0.id == app.arrangement.shownProfile } }

    private func show() {
        isHidden = !app.arrangement.showsProfiles
        guard let shown else { return }
        let ink = SidebarInk.of(app)
        glyph.image = shown.glyph
        badge.layer?.backgroundColor = shown.hue.ink(false).cgColor   // its darker shade, under which white reads
        badge.layer?.cornerRadius = Metrics.iconSlot / 2
        name.stringValue = shown.title
        name.font = ink.font
        name.textColor = ink(.dim)
        toolTip = String(localized: "Profile: \(shown.title)")
        setAccessibilityLabel(toolTip)
    }

    /// The profiles, the shown one checked, and New Profile….
    var profiles: NSMenu {
        let menu = NSMenu(), app = app
        for profile in app.arrangement.profiles {
            let item = menu.add(profile.title) { app.arrangement.showProfile(profile.id) }
            item.image = profile.glyph
            item.state = profile.id == app.arrangement.shownProfile ? .on : .off
        }
        menu.addItem(.separator())
        menu.add(String(localized: "New Profile…")) { SettingsWindow.show(app, section: "profiles") }
        return menu
    }

    override func mouseDown(with event: NSEvent) {
        profiles.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.maxY + Metrics.gapTight), in: self)
    }
    override func accessibilityPerformPress() -> Bool {
        mouseDown(with: NSEvent())
        return true
    }
}

extension SidebarController {
    /// Lists another profile's projects when the sidebar's profile changes (the foot's menu, a swipe, opening a project
    /// of another profile), the list sliding in from the side it went to. A two-finger swipe across the list goes to
    /// the next profile or the one before.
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
