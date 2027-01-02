import AppKit
import Core
import DesignKit
import Testing

@testable import AppTestKit
@testable import BuiltinIssues
@_spi(Window) @testable import KelpKit

// The agent that made a pull request: its logo and name in the row's line and on the pull request's page.

@MainActor private func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

private func pull(_ agent: String?, merge: String? = nil) -> GitHub.PullRequest {
    var pr = GitHub.PullRequest(
        number: 7, title: "T", url: "", author: "ada", headRefName: "b", isDraft: false, state: "OPEN", checks: .init())
    pr.mergeState = merge
    pr.agent = agent
    return pr
}

/// The agent comes after the number and the state, before the author, who is cut first in a narrow panel. The logo
/// stands a thin space before its name, and with no agent the line is as it was.
@MainActor
@Test(arguments: [
    (pull("claude"), "#7 · \u{fffc}\u{2009}Claude Code · ada"), (pull("cursor"), "#7 · \u{fffc}\u{2009}Cursor · ada"),
    (pull("codex", merge: "DIRTY"), "#7 · conflict · \u{fffc}\u{2009}Codex · ada"), (pull(nil), "#7 · ada")
])
func aRowSaysWhichAgentMadeThePullRequest(pr: GitHub.PullRequest, said: String) throws {
    let app = AppModel(builtins: [])
    let row = ForgeRows.pr(pr, worktree: false, unseen: false, maker: PRMaker.words(pr.agent, app))
    let words = try #require(views(row).compactMap { $0 as? NSTextField }.first { $0.stringValue.hasPrefix("#") })
    #expect(words.stringValue == said)
    let end = words.attributedStringValue.length - 1
    let ink = words.attributedStringValue.attribute(.foregroundColor, at: end, effectiveRange: nil)
    #expect(ink as? NSColor === NSColor.secondaryLabelColor)
}

/// A one-colour logo in the line is see-through as the line's words are, in light and dark, where it was black; one with
/// colours of its own keeps them whole, as every logo does elsewhere.
@MainActor
@Test(arguments: [("cursor", true, true), ("cursor", false, false), ("claude", true, false)])
func aOneColourLogoIsInTheLinesGrey(agent: String, quiet: Bool, grey: Bool) throws {
    let logo = try #require(AppModel(builtins: []).catalog.icon(agent, size: 32, quiet: quiet))
    for look in [NSAppearance.Name.aqua, .darkAqua] {
        let rep = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        var words: CGFloat = 0
        NSAppearance(named: look)?.performAsCurrentDrawingAppearance {
            words = NSColor.secondaryLabelColor.usingColorSpace(.sRGB)?.alphaComponent ?? 0
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            logo.draw(in: NSRect(x: 0, y: 0, width: 32, height: 32))
            NSGraphicsContext.restoreGraphicsState()
        }
        let inks = (0..<32).flatMap { x in (0..<32).compactMap { rep.colorAt(x: x, y: $0)?.alphaComponent } }
        #expect(abs((inks.max() ?? 0) - (grey ? words : 1)) < 0.05)
    }
}

/// The label stays beside the line of a chat that works on the pull request, and doesn't make the line taller.
@MainActor @Test func theAgentDoesntMakeTheLineTaller() throws {
    let app = AppModel(builtins: [])
    let heights = [nil, "cursor"].map { agent in
        ForgeRows.pr(pull(agent), worktree: false, unseen: false, maker: PRMaker.words(agent, app)).fittingSize.height
    }
    #expect(heights[0] == heights[1])
}

/// A pull request's page names the agent before the author, with a logo for light and one for dark; with none, nothing.
@MainActor @Test func aPageSaysWhichAgentMadeThePullRequest() throws {
    let app = AppModel(builtins: [])
    func page(_ agent: String?) -> String {
        let view = GitHub.PRView(pr: pull(agent), body: "", baseRefName: "main", files: [], comments: [])
        return ForgePage.pr(view, checks: nil, block: nil, maker: PRMaker.html(agent, app))
    }
    let made = page("cursor")
    let pictures = made.matches(of: #/(?:src|srcset)="(data:image\/png;base64,[^"]+)"/#).map { String($0.output.1) }
    #expect(pictures.count == 2 && Set(pictures).count == 2)   // a one-colour logo is in each look's grey
    #expect(made.contains("</picture> Cursor · ada"))
    #expect(!page(nil).contains("<picture>") && page(nil).contains("</span> ada"))
}

/// What was written on GitHub reads as it does there, where one `~` strikes words out too.
@MainActor @Test func aPageStrikesOutWhatGitHubDoes() {
    let view = GitHub.PRView(
        pr: pull(nil), body: "~old~", baseRefName: "main", files: [],
        comments: [.init(author: "ada", body: "~gone~", createdAt: "")])
    let page = ForgePage.pr(view, checks: nil, block: nil)
    #expect(page.contains("<del>old</del>") && page.contains("<del>gone</del>"))
}
