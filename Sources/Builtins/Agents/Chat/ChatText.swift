import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

extension SettingKeys {
    /// How large the text of a chat's messages is, in points. The rest of the chat's text goes with it.
    static let chatFontSize = Setting<Double>("chat.fontSize", TextSize.reading)
}

/// How much larger than usual the text of every chat is, as `TextSize.scale` is for the chrome: messages, answers,
/// steps and the field (⌘+, ⌘− and ⌘0 in a chat).
@MainActor
enum ChatText {
    /// Observed, so a view that asks for one of its fonts is drawn again when it changes.
    @Observable
    fileprivate final class Look { var scale: CGFloat = 1 }
    private static let look = Look()
    static var scale: CGFloat { look.scale }

    static func of(_ points: CGFloat) -> CGFloat { TextSize.of(points * scale) }

    /// Keeps to the setting, for as long as Kelp runs.
    static func follow(_ app: AppModel) {
        track(owner: look) {
            app.settings[SettingKeys.chatFontSize]
        } changed: {
            look.scale = min(2, max(0.7, $0 / TextSize.reading))
        }
    }

    /// One point larger or smaller, or as it comes (nil).
    static func zoom(by step: Double?, _ app: AppModel) {
        let size = app.settings[SettingKeys.chatFontSize]
        app.settings.set(SettingKeys.chatFontSize, step.map { min(28, max(10, size + $0)) })
    }
}

extension EnvironmentValues {
    /// How much larger the words of an answer are where it is shown than in a chat.
    @Entry var answerScale: CGFloat = 1
}

/// The chrome's fonts at the size of the chats' text.
extension NSFont {
    @MainActor static func chat(_ size: CGFloat, weight: Weight = .regular) -> NSFont {
        .ui(size * ChatText.scale, weight: weight)
    }
    @MainActor static func chatMono(_ size: CGFloat) -> NSFont { .uiMono(size * ChatText.scale) }
}

extension Font {
    @MainActor static func chat(_ size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        .ui(size * ChatText.scale, weight: weight)
    }
    @MainActor static func chatMono(_ size: CGFloat) -> Font { .uiMono(size * ChatText.scale) }
}
