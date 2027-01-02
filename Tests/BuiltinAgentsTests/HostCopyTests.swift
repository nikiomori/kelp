import AppKit
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

/// The banners standing in the app's windows, with the views they hold.
@MainActor private func copyBanners() -> [(text: String, views: [NSView])] {
    func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    let views = NSApp.windows.compactMap { $0.contentView?.superview ?? $0.contentView }.flatMap(all)
    return views.filter { String(describing: type(of: $0)) == "BannerCard" }.map {
        (all($0).compactMap { ($0 as? NSTextField)?.stringValue }.joined(separator: " "), all($0))
    }
}

/// What a copy came back with, once it's done, and how often it waited to show its banner.
@MainActor private final class Copied {
    var path: String??
    var waited = 0
}

extension OneAtATime {
    /// A copy from a host that goes on past its quiet time shows a banner with Cancel, which goes once the copy is
    /// done; one done sooner, or a file already here, shows none. After Cancel nothing opens.
    @Test(
        arguments: [
            (false, "devbox", false, false, "/tmp/screen.mov"), (true, "devbox", false, true, "/tmp/screen.mov"),
            (true, "devbox", true, true, nil), (true, nil, false, false, "/tmp/screen.mov")
        ] as [(Bool, String?, Bool, Bool, String?)])
    func aSlowCopyFromAHostShowsABannerWithCancel(
        slow: Bool, host: String?, cancel: Bool, banner: Bool, opens: String?
    ) async throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        let words = "Copying screen.mov from devbox…", copy = Copied()
        let (quietGate, quietOver) = AsyncStream<Void>.makeStream(),
            (copyGate, copyDone) = AsyncStream<Void>.makeStream()
        let quiet = HostCopy.quiet
        HostCopy.quiet = {
            copy.waited += 1
            for await _ in quietGate { return }
            throw CancellationError()
        }
        defer { HostCopy.quiet = quiet }
        if slow { quietOver.yield() } else { copyDone.yield() }
        Task {
            copy.path = .some(
                await HostCopy.copy("screen.mov", from: host) {
                    for await _ in copyGate { return "/tmp/screen.mov" }
                    return nil   // cancelled
                })
        }
        if banner {
            try await waitFor(10) { copyBanners().contains { $0.text.contains(words) } }
            let card = try #require(copyBanners().first { $0.text.contains(words) })
            let button = card.views.lazy.compactMap { $0 as? NSButton }.first { $0.title == "Cancel" }
            if cancel { click(try #require(button)) } else { copyDone.yield() }
        } else if slow {
            copyDone.yield()
        }
        #expect(try await waitFor(10) { copy.path != nil })
        #expect(copy.path == .some(opens) && copy.waited == (host == nil ? 0 : 1))
        #expect(try await waitFor(5) { !copyBanners().contains { $0.text.contains(words) } })   // gone once done
    }
}
