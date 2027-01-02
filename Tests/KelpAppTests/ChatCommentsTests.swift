import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import BuiltinGit
@_spi(Window) @testable import KelpKit

private func comment(_ file: String, in workspace: String = "w", author: String? = nil) -> DiffComment {
    var comment = DiffComment(worktreeId: workspace, file: file, startLine: 3, endLine: 3, quote: "", text: "why?")
    comment.author = author
    return comment
}

/// The chip in the field names the file while there is only one.
@Test(
    arguments: [
        (["src/theme.ts", "src/theme.ts"], "2 comments on theme.ts"),
        (["src/theme.ts", "src/card.ts"], "2 comments")
    ])
@MainActor func theChipSaysWhatWaits(files: [String], words: String) {
    #expect(ChatComments.words(files.map { comment($0) }) == words)
}

/// A message sent with comments shows as the words typed, with the comments apart.
@Test(
    arguments: [
        ("Fix this one.\n\n\(CommentSend.heading)\nrest", "Fix this one.", true),
        ("\(CommentSend.heading)\nrest", "", true),
        ("Fix this one.", "Fix this one.", false),
        (
            ChatExtra.message("Fix this one.", [("@Changes", "+a")]) + "\n\n\(CommentSend.heading)\nrest",
            "Fix this one.", true
        )
    ])
@MainActor func aSentMessageShowsTheWordsTyped(text: String, words: String, comments: Bool) {
    let split = PromptBand.split(text)
    #expect(split.words == words && (split.comments != nil) == comments)
}

@Test(
    arguments: [
        ("Theme file (Recommended)", "Theme file", true), ("Theme file (recommended) ", "Theme file", true),
        ("(Recommended) first", "(Recommended) first", false), ("Theme file", "Theme file", false)
    ])
@MainActor func anAnswerSaysItIsRecommendedApart(label: String, words: String, recommended: Bool) {
    #expect(AskWords.split(label) == (words, recommended))
}

extension AppOfItsOwn {
    /// With a chat's field beside the diff, the user's comments go from there, so the bar's Comment and Send to Agent
    /// leave; a reviewer agent's findings are still picked and sent from the bar.
    @Test func theDiffsBarLeavesCommentsToTheChatBeside() {
        let bare = BareApp(), vc = DiffViewController(app: bare.app)
        _ = vc.view
        vc.worktreeId = bare.workspace.id
        func shown() -> [Bool] {
            vc.placeCommentButtons()
            return [!vc.commentButton.isHidden, !vc.sendButton.isHidden]
        }
        vc.notes.saved = [comment("a", in: bare.workspace.id)]
        #expect(shown() == [true, true])
        bare.app.reviewComments.fields["chat"] = "elsewhere"
        #expect(shown() == [true, true])
        bare.app.reviewComments.fields["chat"] = bare.workspace.id
        #expect(shown() == [false, false])
        vc.notes.saved.append(comment("a", in: bare.workspace.id, author: "codex"))
        #expect(shown() == [false, true])
    }
}
