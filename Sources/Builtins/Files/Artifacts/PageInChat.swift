import AppKit
import Core
import CryptoKit
import DesignKit
import KelpKit
import SwiftUI
import WebKit
import os

/// A page an agent made, in its chat: a still picture as wide as the chat's words. After a click the page itself is in
/// the picture's place, to point at, click in and scroll, until Esc or a click elsewhere. A review opens in its tab
/// instead, where its answers are written into the page. A chat can have many pages, so each is drawn only once it is
/// scrolled near. Limit: a page the user changes by hand is drawn again once the chat goes on, as the chat learns of a
/// page's change with what its agent did.
struct PageInChat: View {
    let item: ArtifactItem
    /// Its agent doesn't work on it, so it may be drawn (`ListedPages.view`).
    var rests = true
    let app: AppModel, open: () -> Void
    @Binding var sight: ListedPages.Sight
    @State private var image: NSImage?
    /// What the picture was drawn from (`look`).
    @State private var drawn: String?
    /// How tall it stands until its picture is there: as the one kept, or as most pages are.
    @State private var tall = Metrics.chatPage
    @State private var width: CGFloat = 0
    /// Whether it is in sight, or less than what the chat shows away from it.
    @State private var isNear = false
    @State private var scroll = ChatPageScroll()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous)
        Group {
            if let picture {
                Image(nsImage: picture).resizable().scaledToFit().overlay {
                    if sight == .live {
                        LivePage(
                            path: item.target, dark: scheme == .dark, scrolls: picture.size.height >= Metrics.chatPage,
                            app: app
                        ) { sight = .still }
                        .id(scheme)   // a page of its own in light and in dark
                    }
                }
            } else {
                Color(nsColor: .fillRest).frame(height: tall)
            }
        }
        .frame(maxWidth: .infinity).clipShape(shape)
        .overlay { shape.strokeBorder(Color(nsColor: .separatorColor)) }
        .overlay {
            if sight == .live {
                shape.inset(by: -Metrics.lineGap - Metrics.strokeBold / 2)
                    .stroke(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: Metrics.strokeBold)
            }
        }
        .background { ChatPageScroll.Finder(scroll: scroll).allowsHitTesting(false) }
        .contentShape(shape)
        .onTapGesture(perform: click)
        .accessibilityElement(children: sight == .live ? .contain : .ignore)
        .accessibilityLabel(item.title).accessibilityAddTraits(.isButton).accessibilityAction { click() }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width.rounded()
        } action: {
            width = $0
        }
        .onGeometryChange(for: Bool.self) { place in
            guard let seen = place.bounds(of: .scrollView) else { return true }
            return seen.insetBy(dx: 0, dy: -seen.height).intersects(CGRect(origin: .zero, size: place.size))
        } action: {
            isNear = $0
        }
        .task(id: look) { await makeRoom() }
        .task(id: isNear && rests ? look : nil) { await draw() }
    }

    /// The picture made for here, or until then the one shown last: a page changed again is drawn further down in its
    /// chat, and there the older picture stays until the new one is made.
    private var picture: NSImage? { image ?? app.part { ChatPageShots() }.shown.object(forKey: last) }
    private var last: NSString { "\(item.target) \(scheme)" as NSString }
    /// The page's version, as wide as here, in light or dark.
    private var look: String { "\(item.modified ?? item.created) \(width) \(scheme)" }

    private func click() {
        guard item.type != Artifacts.Kind.review.rawValue else { return open() }
        if picture != nil { sight = .live }
    }

    /// Takes the room its kept picture will need, so nothing moves when the chat is scrolled to it.
    private func makeRoom() async {
        guard width > 0, image == nil else { return }
        let kept = await app.part { ChatPageShots() }.height(item, width: width, dark: scheme == .dark)
        if let kept, !Task.isCancelled { scroll.stays { tall = kept } }
    }

    private func draw() async {
        let look = look, shots = app.part { ChatPageShots() }
        guard isNear, rests, width > 0, drawn != look else { return }
        do {
            if drawn != nil { try await Task.sleep(for: .milliseconds(200)) }   // the pane is being made wider: at rest
            let made = try await shots.picture(item, width: width, dark: scheme == .dark)
            guard !Task.isCancelled else { return }
            if let made { shots.shown.setObject(made, forKey: last) }
            scroll.stays {
                if let made { (image, drawn) = (made, look) }
                if sight == .empty { sight = made == nil ? .missing : .still }
            }
        } catch { if !Task.isCancelled, drawn == nil { scroll.stays { sight = .missing } } }
    }
}

/// What a page's chat scrolls in.
@MainActor private final class ChatPageScroll {
    private weak var page: NSView?

    /// Lets `change` make the page taller or shorter. With the page's top over what the chat shows, what is under the
    /// page stays where it is: the user reads there, on the way up.
    func stays(_ change: () -> Void) {
        guard let page, let scroll = page.enclosingScrollView, let chat = scroll.documentView else { return change() }
        let window = page.window, seen = scroll.contentView
        window?.layoutIfNeeded()   // what else has come meanwhile
        let isOver = page.convert(page.bounds, to: chat).minY < seen.bounds.minY
        let toEnd = chat.frame.height - seen.bounds.minY
        change()
        guard isOver else { return }
        window?.layoutIfNeeded()
        seen.scroll(to: NSPoint(x: seen.bounds.minX, y: chat.frame.height - toEnd))
        scroll.reflectScrolledClipView(seen)
    }

    /// Behind the page, to find it.
    struct Finder: NSViewRepresentable {
        let scroll: ChatPageScroll
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            scroll.page = view
            return view
        }
        func updateNSView(_ view: NSView, context: Context) {}
    }
}

/// The pictures of pages in chats, drawn one at a time. Each is kept as a PNG beside the overview's
/// (`ArtifactPictures`), so a chat opens with its pages in place: for a page in light or dark only the last one.
/// Limit: a page that is deleted leaves its last picture behind.
@MainActor
final class ChatPageShots {
    private let folder: URL
    /// How long a page may load (`ArtifactShots`).
    private let wait: TimeInterval
    /// The picture being drawn, or waiting for its turn, that was asked for last.
    private var last: Task<Void, Never>?
    /// The few pictures shown last, by their page and its look. Each takes up to 5 MB.
    let shown = NSCache<NSString, NSImage>()
    init(folder: URL = Paths.root.appendingPathComponent("artifact-pictures"), wait: TimeInterval = 5) {
        (self.folder, self.wait) = (folder, wait)
        shown.countLimit = 4
    }

    /// nil when the page isn't on this Mac, or couldn't be drawn.
    func picture(_ item: ArtifactItem, width: CGFloat, dark: Bool) async throws -> NSImage? {
        let path = item.target, file = file(item, width: width, dark: dark)
        if let kept = await Task.detached(operation: { ArtifactPictures.picture(at: file) }).value {
            return NSImage(cgImage: kept.image, size: kept.size)
        }
        let before = last, wait = wait
        let mine = Task { () throws -> (image: NSImage, isWhole: Bool)? in
            await before?.value
            try Task.checkCancellation()
            guard let face = await Task.detached(operation: { PageFace.read(path, dark: dark) }).value else {
                return nil
            }
            let base = URL(fileURLWithPath: path).deletingLastPathComponent()
            // A web view of its own, which goes with it: pages are drawn seldom, and one kept would take memory.
            let shots = ArtifactShots(wait: wait)
            return try await shots.picture(face, base: base, width: width, dark: dark).map { ($0, shots.isWhole) }
        }
        last = Task { _ = await mine.result }
        let drawn = try await withTaskCancellationHandler {
            try await mine.value
        } onCancel: {
            mine.cancel()
        }
        if let drawn, drawn.isWhole { keep(drawn.image, in: file) }   // else it is drawn again the next time
        return drawn?.image
    }

    /// How tall the page's kept picture is. nil when there is none.
    func height(_ item: ArtifactItem, width: CGFloat, dark: Bool) async -> CGFloat? {
        let file = file(item, width: width, dark: dark)
        return await Task.detached { ArtifactPictures.size(at: file)?.height }.value
    }

    /// Named by the page and its look, then by what was drawn.
    func file(_ item: ArtifactItem, width: CGFloat, dark: Bool) -> URL {
        func name(_ words: String) -> String {
            SHA256.hash(data: Data(words.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        }
        let drawn = name("\(item.modified ?? item.created)|\(Int(width))")
        return folder.appendingPathComponent("\(name("\(item.target)|\(dark)"))-\(drawn).png")
    }

    /// Keeps the picture in place of those of the same page drawn before.
    private func keep(_ image: NSImage, in file: URL) {
        guard let bits = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let size = image.size
        Task.detached(priority: .utility) {
            Logger.kelp("artifacts").attempt("keeping a page's picture") {
                try ArtifactPictures.write(bits, size: size, to: file)
                let folder = file.deletingLastPathComponent(), page = file.lastPathComponent.prefix { $0 != "-" } + "-"
                for old in try FileManager.default.contentsOfDirectory(atPath: folder.path)
                where old.hasPrefix(page) && old != file.lastPathComponent {
                    try FileManager.default.removeItem(at: folder.appendingPathComponent(old))
                }
            }
        }
    }
}

/// The page itself in its picture's place.
private struct LivePage: NSViewRepresentable {
    let path: String, dark: Bool, scrolls: Bool, app: AppModel, leave: () -> Void
    func makeNSView(context: Context) -> PageWeb {
        let web = PageWeb(app: app, scrolls: scrolls, leave: leave)
        web.show(path, dark: dark)
        return web
    }
    func updateNSView(_ web: PageWeb, context: Context) {}
}

/// It is closed off as in its tab (`PreviewLinks`): no scripts of its own, and its links open elsewhere. What it shows
/// from the web is asked for without the user's sign-ins.
final class PageWeb: WKWebView {
    private let links: PreviewLinks, scrolls: Bool, wait: TimeInterval, leave: () -> Void
    private var face: PageFace?, stands = false
    private var loads: NSKeyValueObservation?
    /// With a font or a picture that never comes, the page is shown as far as it is.
    private let late = Debounce()
    /// Watches the mouse while the page is on screen, and whether it was last pressed outside the page.
    private var clicks: Any?, pressedOutside = false
    /// What had the keys before the page.
    private weak var before: NSResponder?

    /// `wait` is how long it may load.
    init(app: AppModel, scrolls: Bool, wait: TimeInterval = 5, leave: @escaping () -> Void) {
        links = PreviewLinks(app: app)
        (self.scrolls, self.wait, self.leave) = (scrolls, wait, leave)
        let config = WKWebViewConfiguration.pooled()
        config.websiteDataStore = .nonPersistent()
        super.init(frame: .zero, configuration: config)
        navigationDelegate = links
        links.onEnded = leave
        alphaValue = 0   // the picture shows until the page stands
        loads = observe(\.isLoading) { [weak self] _, _ in
            MainActor.assumeIsolated {   // WebKit changes it on the main thread
                if self?.isLoading == false { self?.stand() }
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ path: String, dark: Bool) {
        appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        Task {
            guard let face = await Task.detached(operation: { PageFace.read(path, dark: dark) }).value else {
                return leave()
            }
            self.face = face
            let bar = NSScroller.preferredScrollerStyle == .legacy ? PageFace.noScrollBar : ""
            links.load(
                face.html + bar, baseURL: URL(fileURLWithPath: path).deletingLastPathComponent(), scripts: face.scripts,
                pageScripts: face.hasFrames, in: self)
            late.after(wait) { [weak self] in self?.stand() }
        }
    }

    /// Takes its picture's place.
    private func stand() {
        guard let face, !stands else { return }
        stands = true
        Task {
            do { _ = try await face.settle(in: self, plays: true) } catch { return leave() }
            alphaValue = 1
        }
    }

    override func viewWillMove(toWindow new: NSWindow?) {
        super.viewWillMove(toWindow: new)
        guard new == nil, let clicks else { return }
        NSEvent.removeMonitor(clicks)
        self.clicks = nil
        if window?.firstResponder === self { window?.makeFirstResponder(before) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, clicks == nil else { return }
        let had = window.firstResponder as? NSTextView   // a text field's keys go to an editor it borrows
        before = had?.isFieldEditor == true ? had?.delegate as? NSResponder : window.firstResponder
        window.makeFirstResponder(self)
        clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
            self?.pressed(event)
            return event
        }
    }

    /// A click elsewhere is over once the button is up: a button that goes with the page, Open, is still there for it.
    func pressed(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            pressedOutside = event.window !== window || !bounds.contains(convert(event.locationInWindow, from: nil))
        } else if pressedOutside {
            leave()
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { leave() } else { super.keyDown(with: event) }   // Esc
    }

    /// Over a page that is all in sight, the wheel scrolls the chat.
    override func scrollWheel(with event: NSEvent) {
        if scrolls { super.scrollWheel(with: event) } else { nextResponder?.scrollWheel(with: event) }
    }
}
