// The speaker on a tab that plays sound (a web page's).
import AppKit
import DesignKit

/// A tab that can play sound: its speaker mutes it.
@MainActor
package protocol SoundingTab: TabContent {
    /// Whether it makes sound, or is muted. nil shows no speaker on its tab and its row.
    var sound: TabSound? { get }
    /// Mutes the tab, or unmutes it (a click on its speaker).
    func toggleSound()
}

/// The speaker on a web page's tab and on its row in the sidebar.
package enum TabSound {
    case playing, muted
    package var icon: NSImage? {
        switch self {
        case .playing: .symbol("speaker.wave.2", String(localized: "Playing sound"))
        case .muted: .symbol("speaker.slash", String(localized: "Muted"))
        }
    }
    /// What a click on the speaker does.
    package var action: String { self == .playing ? String(localized: "Mute Tab") : String(localized: "Unmute Tab") }
}

extension TabButton {
    func prepareSpeaker() {
        speaker.symbolConfiguration = .chrome(Metrics.iconSmall)
        speaker.radius = nil
        speaker.onClick = { [weak self] in self?.soundTapped() }
    }

    func showSpeaker(_ sound: TabSound?) {
        speaker.isHidden = sound == nil
        speaker.image = sound?.icon
        speaker.toolTip = sound?.action
        showActions()
    }

    /// The tab's buttons, as VoiceOver's actions on it: Close Tab, and the speaker's while it shows.
    func showActions() {
        let sound = item?.sound.map { ($0.action, { (tab: TabButton) in tab.soundTapped() }) }
        let all = [(String(localized: "Close Tab"), { (tab: TabButton) in tab.closeTapped() }), sound].compactMap { $0 }
        setAccessibilityCustomActions(
            all.map { name, run in
                NSAccessibilityCustomAction(name: name) { [weak self] in
                    MainActor.assumeIsolated { if let self { run(self) } }
                    return true   // accessibility actions come on main
                }
            })
    }

    private func soundTapped() { if let id = item?.id { strip?.onSound?(id) } }
}
