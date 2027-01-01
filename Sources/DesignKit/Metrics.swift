import AppKit

/// The design's sizes (tokens.json of the Kelp design system): rows and bars, insets, radii, durations. Rows and bars
/// that hold chrome text are measured for normal text, so read them through `TextSize.of`.
public enum Metrics {
    // Bars
    public static let panelHeader: CGFloat = 36   // an inspector panel's bar
    public static let contentBar: CGFloat = 32   // a tab's toolbar (diff, Markdown, notebook, browser)
    public static let barTwoLine: CGFloat = 48   // a bar of two lines under it: who has a web page, what happens there
    public static let statusBar: CGFloat = 24   // under an editor tab, breadcrumbs, a chat's commands (`Bar.status`)
    public static let toggleRoom: CGFloat = 48   // what a bar keeps clear at its right for the inspector's toggle
    public static let inspectorNarrowest: CGFloat = 240   // the least the inspector narrows to
    /// The system title bar's height (28 pt before macOS 26, 32 after), which the window's own bar takes.
    @MainActor public static let titleBar = NSWindow.frameRect(forContentRect: .zero, styleMask: [.titled]).height

    // Rows
    public static let row: CGFloat = 24   // one line in the inspector
    public static let rowTwoLine: CGFloat = 40   // a name with a line under it
    public static let rowSection: CGFloat = 28   // a section's title over its rows
    public static let rowMenu: CGFloat = 32   // Quick Open, the switcher
    public static let rowCard: CGFloat = 36   // a choice in a grouped card (the empty workspace's)
    public static let countCapsule: CGFloat = 16   // a section's count on its capsule
    public static let countBadge: CGFloat = 14   // a count on an icon or a segment (`CountCapsule.badge`)
    public static let rowPlateInset: CGFloat = 6   // a row's hover and selection plate, in from the list's sides

    // Spacing
    public static let inset: CGFloat = 12   // a panel's edge to its content
    public static let insetTrailing: CGFloat = 8   // a bar's edge to its last icon
    public static let indentStep: CGFloat = 12   // one outline level: the file tree, a group's rows (sidebar: 12)
    public static let gap: CGFloat = 6   // between a bar's controls; icon to label in a row
    public static let gapWide: CGFloat = 8   // between separate controls in a tab's bar, a banner, or a sheet's buttons
    public static let lineGap: CGFloat = 2   // between a row's two lines
    public static let gapTight: CGFloat = 4   // a count's digits to its capsule's edge
    public static let emptyLift: CGFloat = 40   // an empty state sits this far over the middle
    public static let sheetInset: CGFloat = 20
    // A page (a tab of data: a server, Usage, a machine): its content's sides, its top and bottom, and the space
    // between its blocks. A title stands `gapWide` over what it names. A table across the page and split panes have
    // no margins.
    public static let pageInset: CGFloat = 20
    public static let pageTop: CGFloat = 16
    public static let blockGap: CGFloat = 20
    public static let pageColumn: CGFloat = 560   // the widest a page's column of text and facts runs
    public static let pageNarrow: CGFloat = 432   // under it a page's two columns are one: two of 200, 32 apart
    public static let sourceList: CGFloat = 210   // a page's list of sources down its left side (Tasks, Artifacts)
    public static let searchField: CGFloat = 190   // a filter field given a width of its own (a page's bar)
    public static let numberField: CGFloat = 56   // a number's field beside its stepper
    public static let settingField: CGFloat = 240   // a text setting's field, on every Settings page
    public static let wordsRoom: CGFloat = 200   // the least a row's words keep beside its buttons, which else go under
    // A chat: the sides of the user's messages and of the field, and the field's foot; the space between two turns,
    // which is also how far words stand in from a message's sides; and the send button.
    public static let chatInset: CGFloat = 14
    public static let smallPage = CGSize(width: 150, height: 92)   // the picture of an agent's page over its chat
    public static let chatGap: CGFloat = 14
    public static let asideCard: CGFloat = 330   // the card of a question asked beside the chat
    public static let sendButton: CGFloat = 28
    // A conversation that has the page to itself (`TextSize.talk`): who speaks, its send button, and the corners of its
    // field and of the user's messages.
    public static let talkLogo: CGFloat = 26
    public static let talkSend: CGFloat = 34
    public static let radiusTalk: CGFloat = 20
    // What was done, beside a chat's words: its width, the space before it, and what stays free after it.
    public static let chatWork: CGFloat = 220
    public static let chatWorkGap: CGFloat = 24
    public static let chatWorkEdge: ClosedRange<CGFloat> = 32...41
    // The marks at a chat's edge, one for each of the user's messages: a mark's size, the one read now, and the space
    // each has.
    public static let chatMark = CGSize(width: 10, height: 2.5)
    public static let chatMarkNow: CGFloat = 18
    public static let chatMarkStep: CGFloat = 12
    public static let readingGap: CGFloat = 5   // between lines of `TextSize.reading`, 22 pt a line
    public static let chatPicture: CGFloat = 320   // the tallest a picture alone in the chat is drawn
    public static let chatPictureRow: CGFloat = 160   // the height of several in a row
    public static let chatPage: CGFloat = 400   // the tallest an agent's page in the chat is drawn; a click scrolls it
    public static let commentCard: CGFloat = 500   // the widest a comment's card under a line of a diff grows
    public static let diffNumber: CGFloat = 52   // a diff's column of line numbers
    public static let menuDrop: CGFloat = 4   // how far under its button a menu opens (`popUpMenuBelow`)

    // Radii
    public static let radiusXS: CGFloat = 4   // chips, swatches
    public static let radiusSM: CGFloat = 6   // a row's selection and an icon button's hover
    public static let radiusMD: CGFloat = 8   // small controls floating in a tab (find bar), a chat's messages
    public static let radiusLG: CGFloat = 10   // the editor card, a banner, overlays inside a pane
    public static let radiusXL: CGFloat = 12   // floating panels (switcher, slide-out panel), a chat's field

    // Controls
    public static let control: CGFloat = 22   // a control's height: an icon button, a text button, a segment, a chip

    // Icons
    public static let iconButton: CGFloat = control   // an icon-only button's square
    public static let iconPoint: CGFloat = 13   // its symbol's point size
    public static let iconMenu: CGFloat = 20   // the icon of a big menu row, a section tile in Settings
    public static let appIcon: CGFloat = 16   // an app's own icon in an icon button (the browser a page opens in)
    public static let iconSlot: CGFloat = 16   // the square a row's or a tab's small icon sits in (a file's, a tab's ✕)
    public static let mark: CGFloat = 12   // the square of a state's mark by a name: an agent's status, a CI run
    public static let markMenu: CGFloat = 14   // that mark in a menu's row
    public static let markCorner: CGFloat = 8   // that mark on a logo's corner
    public static let dot: CGFloat = 6   // the dot that says something changed (`Dot`)
    public static let dotState: CGFloat = 8   // Settings' state dot (`StateDot`)
    public static let tileRow: CGFloat = 16   // an icon tile in a row, a tab or a card
    public static let tilePage: CGFloat = 36   // the icon beside a page's title
    public static let tileFile: CGFloat = 88   // a file kept with a task: its picture's square on the task's page
    public static let meter: CGFloat = 4   // a meter bar's thickness
    public static let meterThin: CGFloat = 3   // an upright meter's in a row's line: a machine's readings
    public static let letterColumn: CGFloat = 12   // a file's git letter (M, A, D) beside its name
    public static let legendDot: CGFloat = 6   // a series' dot by its name in a chart's key
    public static let plansChart: CGFloat = 200   // the Usage tab's chart of every plan limit through its window
    public static let chartPoint: CGFloat = 36   // a point on a chart's line (its area, as Charts sizes symbols)
    public static let chartDash: [CGFloat] = [4, 4]   // a chart's line of reference: an average, an even pace
    public static let chartDot: [CGFloat] = [1.5, 3]   // a chart's line ahead of now: where a pace ends
    /// The weight of every symbol in the chrome. Medium draws about the 1.3 pt line of Kelp's own glyphs (the branch,
    /// the checklist), so the system's symbols and Kelp's read as one set; regular was a hairline beside them.
    public static let iconWeight: NSFont.Weight = .medium
    // A symbol's size by where it sits. `NSImage.SymbolConfiguration.chrome` and `Font.symbol` give each one the one
    // weight.
    public static let iconTiny: CGFloat = 9   // a chevron, a tab's ✕, an arrow beside a count
    public static let iconSmall: CGFloat = 11   // beside a row's text: a tab's icon, a row's mark
    public static let iconLarge: CGFloat = 15   // a choice's icon in a grouped card; an extension's in the library
    public static let iconEmpty: CGFloat = 28   // an empty state's icon
    public static let iconHero: CGFloat = 40   // the one big symbol of an empty window or workspace
    public static let iconGap: CGFloat = 2   // between two icon buttons side by side
    public static let iconGlow: CGFloat = 7   // the blur of a project's colour around its icon
    public static let chatColumn: CGFloat = 360   // the least a chat keeps when a file comes beside two of them
    public static let paneDim: CGFloat = 0.5   // how far a pane without focus fades toward the background
    public static let unlit: CGFloat = 0.25   // off the pointer's path in a drawn map; a lapsed pairing code
    public static let stroke: CGFloat = 1.4   // a drawn ring or curve: a map's nodes, a list's lanes
    public static let hairline: CGFloat = 1   // the thinnest drawn line: hatching
    public static let handle = CGSize(width: 4, height: 46)   // what an edge between two cards is pulled by
    public static let sheetEdge: CGFloat = 0.5   // the line round a chat's field, a pixel on a Retina screen
    public static let underline: CGFloat = 1.5   // the line under what is chosen: a tab, a page's name in a bar
    public static let strokeBold: CGFloat = 2   // a drawn line that stands out: a lit path, a selection ring
    public static let markRadius: CGFloat = 2   // the corners of a small drawn square: an edited file's mark
    public static let dotRadius: CGFloat = 3   // a small drawn dot: where the agent is now
    public static let cardWidth: CGFloat = 300   // the widest a card under the pointer grows
    public static let zoom: ClosedRange<CGFloat> = 0.3...2   // how far a drawn map zooms out and in
    public static let zoomReadable: CGFloat = 0.6   // the smallest a fitted map shrinks to, its words still read
    public static let zoomStep: CGFloat = 1.25   // one press of Zoom In (Zoom Out divides by it)
    public static let dash: [CGFloat] = [2, 1.5]   // a dashed ring: a place outside, a question
    public static let tabDim: CGFloat = 0.7   // the opacity a dimmed tab strip's tabs keep
    public static let unavailable: CGFloat = 0.5   // what can't open now (a page with no copy here, offline)

    // Segments: one icon of a segmented capsule (the inspector's panels), `iconGap` apart from each other and from the
    // capsule's edge. The symbol is as big as the title bar's toggles, which the capsule sits beside.
    public static let segment = CGSize(width: 36, height: control)
    public static let segmentPoint: CGFloat = 14
    // The capsule's height; half of it is its radius.
    public static var segmentCapsule: CGFloat { segment.height + 2 * iconGap }

    // Sheets
    public static let sheetWidth: CGFloat = 480
    public static let popoverWidth: CGFloat = 300   // a popover's text column, inside its `popoverInset`
    public static let popoverWide: CGFloat = 320   // a popover of commits (the commit card, sync)
    public static let popoverInset: CGFloat = 12   // a popover's edge to its content (`Popover.make`)
    public static let sheetWide: CGFloat = 640   // a sheet of code or data (Databases, Replace)
    public static let bannerWidth: CGFloat = 340   // every banner's
    public static let bannerIcon: CGFloat = 24   // an agent's icon on its banner (a sign is `iconSlot`)
    public static let codeCardWidth: CGFloat = 440   // a popover of code (docs, a change): lines read better wide
    public static let alertAccessory: CGFloat = 400   // the width of the fields a question sheet holds
    public static let formLabel: CGFloat = 96   // a field's name beside it, right-aligned
    public static let switcherWidth: CGFloat = 440   // the ⌃Tab switcher's card
    public static let quickOpenWidth: CGFloat = 640   // Quick Open's panel
}

extension NSImage.SymbolConfiguration {
    /// The configuration of a symbol in the chrome: the one weight (`Metrics.iconWeight`) at a size from Metrics.
    public static func chrome(_ size: CGFloat = Metrics.iconPoint) -> NSImage.SymbolConfiguration {
        .init(pointSize: size, weight: Metrics.iconWeight)
    }
}

/// How long things move, and nothing under Reduce Motion.
@MainActor
public enum Motion {
    // The 120 / 180 / 240 / 320 ms scale (canvas 7.4, picked by eye against 150 / 200 / 300; 320 is `fold`). Things
    // come in on it, and what leaves goes in about two thirds of that, because nobody waits to watch it go.
    public nonisolated static let fast: TimeInterval = 0.12   // hover, icons moving, the picture of what went fading
    public nonisolated static let hoverOut: TimeInterval = 0.08   // a hover plate going: two thirds of `fast`
    public nonisolated static let base: TimeInterval = 0.18   // a panel sliding
    public nonisolated static let leave: TimeInterval = 0.17   // a banner going: two thirds of what it took to come in
    public nonisolated static let appear: TimeInterval = 0.24   // a row, a banner or Quick Open coming in, the glow
    // A panel of its own (Quick Open) comes in from this a little smaller, about its top, and goes to `goneScale`.
    public static let comeScale: CGFloat = 0.97
    public static let goneScale: CGFloat = 0.98
    public static let disappear: TimeInterval = 0.27   // the glow going, two thirds of the 0.4 it was
    public static let press: TimeInterval = 0.3   // a click's dip and spring
    public static let hold: TimeInterval = 0.5   // a button held this long opens its menu, as Safari's Back does
    public static let linger: TimeInterval = 1.5   // how long "Copied" stays, or a banner after the pointer leaves it
    public static let stagger: TimeInterval = 0.05   // between things that come one after another
    public static let settle: TimeInterval = 0.1   // a row that just got its place, before it moves
    // The line under the row you're on, when you go to another: the old line runs out to its right in two thirds of
    // `appear`, and the new one draws in from the left (in `appear`) once the old is half gone.
    public static let runOut: TimeInterval = 0.16
    public static let drawInAfter: TimeInterval = 0.08
    // How often a loading list's light crosses it, and the beat of the lights that keep time with it.
    public static let shimmer: TimeInterval = 1.6
    // How fast the light crosses a working chat's name, in points a second: the same on a short name and a long one
    // (a pass per name read as a long name racing and a short one crawling).
    public static let lightPace: CGFloat = 90
    // A coloured project's group lighting up under the pointer, and going out. It is slow both ways and eased at both
    // ends, a glow that swells and fades rather than switches (at 240 / 160 ms it read as a flash).
    public static let glowIn: TimeInterval = 0.45
    public static let glowOut: TimeInterval = 0.4
    // A project or workspace folding, with the chevron turning and rows coming and going. It is long enough to follow,
    // and on `soft` so it still answers the click at once (at 180 ms on easeOut it read as a snap).
    public static let fold: TimeInterval = 0.32
    /// Starts moving at once and settles slowly, so it reads as a fold, not a switch. easeInEaseOut read as lag on a
    /// click.
    public static var soft: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.25, 0.8, 0.25, 1) }

    // A hidden panel at the window's edge, as Arc's sidebar does it (measured from a 120 fps recording): the pointer
    // rests at the edge this long before the panel comes, so brushing past it brings nothing. Arc's 0.3 read as lag.
    public static let edgeRest: TimeInterval = 0.1
    /// The panel coming in: in place in about 85 ms, some 5 % past it (13 pt for a sidebar) at 110 ms, and back by
    /// 200 ms. Its damping is 0.7 of critical, so it goes past once and doesn't wobble. Arc's 1 % (0.8) read as no
    /// spring.
    public static func slideIn(_ keyPath: String) -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: keyPath)
        spring.stiffness = 1500
        spring.damping = 54
        spring.duration = spring.settlingDuration
        return spring
    }

    // Switching the main window to another group: the new one is in place at once, and a picture of the old one leaves
    // on top of it, eased in over `switchOut`, shrinking to `switchShrink` about its middle and blurring by
    // `switchBlur` points as it fades. Under it the new group settles from `switchGrow` and `switchDrop` em lower, its
    // tab strip first and each pane `switchStagger` after the one before (`switchSpring`). Its project's icon comes in
    // from `switchPop` on the same spring, the sidebar's pill glides to its row on it, and the window bar's names roll
    // in on it. The first take (170 / 50 / 320 / 40 ms, 6 pt) looked right but felt slow.
    public static let switchOut: TimeInterval = 0.12
    /// How long the old group's picture stays whole before it leaves, for a tab whose content comes a few frames after
    /// the swap (a diff): faded over an area still empty, it read as a fade to white. About two frames.
    public static let switchHold: TimeInterval = 0.03
    public static let switchIn: TimeInterval = 0.24
    public static let switchStagger: TimeInterval = 0.025
    public static let switchShrink: CGFloat = 0.97
    public static let switchGrow: CGFloat = 1.025
    public static let switchDrop: CGFloat = 0.25
    public static let switchBlur: CGFloat = 4
    public static let switchPop: CGFloat = 0.8
    /// The spring the new group settles on: critically damped, so it goes nowhere past where it ends, and about
    /// `switchIn` long to the eye.
    public static func switchSpring(_ keyPath: String) -> CASpringAnimation {
        let spring = CASpringAnimation(perceptualDuration: switchIn, bounce: 0)
        spring.keyPath = keyPath
        spring.duration = spring.settlingDuration
        return spring
    }

    /// A squeezed chat's tab or sidebar row dropping words from its name (`TitleWords`): the words that go fade where
    /// they stood and blur by `wordBlur` points, while the rest slide into their place.
    public static let words: TimeInterval = 0.2
    public static let wordBlur: CGFloat = 3

    // What goes on while a state lasts, one way (a breath takes this long there and this long back).
    public static let spin: TimeInterval = 1   // the ring's turn while the agent works
    public static let wait: TimeInterval = 3   // the turn of the ring of dots while it waits for its command
    public static let pulse: TimeInterval = 0.9   // while compacting
    public static let breathe: TimeInterval = 1.2   // while an agent asks
    public static let flash: TimeInterval = 1.2   // Needs You lights up and fades back

    // A hover card opens once the pointer rests this long on a row (a card already up follows sooner), and closes this
    // long after the pointer leaves.
    public static let hoverOpen: TimeInterval = 0.5
    public static let hoverOpenWarm: TimeInterval = 0.12
    public static let hoverClose: TimeInterval = 0.2
    // How long after a card went the next still opens at `hoverOpenWarm`, so the pointer moving on to the next row
    // isn't made to wait again.
    public static let hoverWarm: TimeInterval = 0.8

    /// Whether to reduce motion, as the Mac says unless `pinned`.
    public static var reduced: Bool { pinned ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Set by tests, so what moves is checked whatever the Mac running them asks for (CI's runners ask for less
    /// motion).
    public static var pinned: Bool?
    /// The scale a press shrinks a view of `size` to: 4 pt off its longer side, and no more than 10 %. A share alone
    /// took 90 pt off a bar under a terminal for the 2 pt it takes off an icon.
    public static func pressDip(_ size: CGSize) -> CGFloat { 1 - min(0.1, 4 / max(size.width, size.height, 1)) }
    /// When an endless animation of this `period` starts: on the clock's beat, in the past, so every ring and glow
    /// keeps step wherever it shows, and one rebuilt carries on from where the others are.
    public static func beat(_ period: TimeInterval) -> CFTimeInterval {
        let now = CACurrentMediaTime()
        return now - fmod(now, period)
    }
    /// `seconds`, or 0 when the person asked for less motion.
    public static func duration(_ seconds: TimeInterval) -> TimeInterval { reduced ? 0 : seconds }
}

extension NSObject {
    /// Runs `selector` on the main thread when Reduce Motion was switched, because what moves on its own (a ring, a
    /// glow, a theme's backdrop) was built for the old setting and would go on as it was.
    @MainActor public func followReduceMotion(_ selector: Selector) {
        let name = NSWorkspace.accessibilityDisplayOptionsDidChangeNotification
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: selector, name: name, object: nil)
    }
}

extension CATransaction {
    /// Runs `body` with implicit actions off, so the layers it changes take their new values at once rather than
    /// easing there over a bare layer's 0.25 s.
    public static func still(_ body: () -> Void) {
        begin()
        setDisableActions(true)
        body()
        commit()
    }
}

extension NSAnimationContext {
    /// Runs `body` with AppKit's own animations (a table's rows, an animator) taking no time.
    public static func still(_ body: () -> Void) {
        runAnimationGroup { context in
            context.duration = 0
            body()
        }
    }
}
