import AppKit
import Core
import DesignKit

/// One preference for all commit agents. An absent override follows the recipe, including future default changes.
enum CommitPromptPreference {
    private static let key = "scm.commitMessageInstructions"

    static func custom(_ defaults: UserDefaults = .standard) -> String? { defaults.string(forKey: key) }

    static func save(_ text: String?, in defaults: UserDefaults = .standard) {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let trimmed, !trimmed.isEmpty, trimmed != RecipeRender.defaultCommitMessageInstructions else {
            defaults.removeObject(forKey: key)
            return
        }
        defaults.set(trimmed, forKey: key)
    }
}

extension SourceControlController {
    func editCommitPrompt() {
        Task {
            let alert = NSAlert(
                question: String(localized: "Commit Message Prompt"),
                detail: String(
                    localized:
                        "Set how every agent writes commit messages. Your project’s commit recipe still applies."),
                action: String(localized: "Save"))
            alert.addButton(withTitle: String(localized: "Reset to Default"))
            let scroll = NSTextView.scrollableTextView()
            scroll.frame.size = NSSize(width: Metrics.alertAccessory, height: Metrics.alertAccessory / 2)
            scroll.borderType = .bezelBorder
            guard let text = scroll.documentView as? NSTextView else { return }
            text.isRichText = false
            text.allowsUndo = true
            text.isAutomaticQuoteSubstitutionEnabled = false
            text.isAutomaticDashSubstitutionEnabled = false
            text.font = .ui(TextSize.row)
            text.string = CommitPromptPreference.custom() ?? RecipeRender.defaultCommitMessageInstructions
            alert.accessoryView = scroll
            alert.window.initialFirstResponder = text
            switch await runSheet(alert) {
            case .alertFirstButtonReturn: CommitPromptPreference.save(text.string)
            case .alertThirdButtonReturn: CommitPromptPreference.save(nil)
            default: break
            }
        }
    }
}
