// How a page runs: what its tab reads of it (`PageReadings`), and the card that shows it.
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WebKit

/// What a browser tab measures its page with: the bar's button, the word beside it that shows only on a slow page, and
/// the page's process as last read.
@MainActor
final class PageMeter {
    static let handler = "kelpReadings"
    let button = IconButton(
        .symbol("slider.horizontal.3"), tip: String(localized: "How This Page Runs, Test Conditions"), target: nil,
        action: nil)
    let slow = PointerButton(title: String(localized: "Slow")) {}
    /// The open card. It is held here, as its window doesn't hold it.
    var card: NSPopover?
    var last: (pid: pid_t, cpu: UInt64, at: UInt64)?
    let tick = Debounce()
    /// Over the page until it draws (PageCover.swift).
    let cover = PageCover()
    /// The page the readings are of. The tab's own address is the next page's a moment before its document comes.
    var read: URL?
}

extension BrowserTab {
    /// Has the page say how it opens, answers and moves, and shows the bar's word while it is slow. The script runs in
    /// Kelp's world, where the page can't see or fake it. It costs nothing while the page stands still: WebKit tells it
    /// of slow clicks, and frames are counted only while the page scrolls, or while the card is open.
    func followReadings() {
        let content = web.configuration.userContentController
        content.add(WeakHandler(self), contentWorld: Self.world, name: PageMeter.handler)
        content.addUserScript(
            WKUserScript(
                source: Self.readingsJS, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Self.world))
        if openedByPage { web.evaluateJavaScript(Self.readingsJS, in: nil, in: Self.world) }   // it is loading already
        meter.button.onClick = { [weak self] in self?.showReadings() }
        meter.slow.onClick = { [weak self] in self?.showReadings() }
        meter.slow.contentTintColor = .textOrange
        track(owner: self) { [weak self] in
            Values(self?.readings.slow, self?.page.url == nil)
        } changed: { [weak self] _ in
            guard let self else { return }
            meter.slow.isHidden = readings.slow == nil
            meter.slow.toolTip = readings.slow
            meter.button.isEnabled = page.url != nil
        }
        track(owner: self) { [weak self] in
            self?.tooBig
        } changed: { [weak self] in
            self?.growth.show([$0].compactMap { $0 })
        }
    }

    /// A new document: its readings start over, and keep what opening took when it is the same page again.
    func readNext() {
        readings = readings.next(samePage: web.url == meter.read)
        meter.read = web.url
        if meter.card?.isShown == true { countFrames(true) }
    }

    func noteReading(_ message: WKScriptMessage) {
        guard let said = message.body as? [String: Double], !noteHolds(said, in: message.frameInfo) else { return }
        if said["drawn"] != nil { showDrawn() }
        if let opens = said["opens"] { readings.opens = opens }
        if let answers = said["answers"] { readings.answers = answers }
        if let moves = said["moves"] { readings.moves = min(moves, PageReadings.mostFrames) }
    }

    static let processKey = "_webProcessIdentifier"
    /// The page's process. WebKit has no public name for it.
    var webProcess: pid_t? { Self.process(of: web) }
    static func process(of web: WKWebView) -> pid_t? {
        guard web.responds(to: Selector((processKey))) else { return nil }
        return (web.value(forKey: processKey) as? NSNumber).map(\.int32Value).flatMap { $0 > 0 ? $0 : nil }
    }

    /// Reads the memory of the page's process, and its CPU since the last reading.
    /// Limit: what the GPU process holds for the page (its layers, its canvases) isn't counted: one serves every page.
    func weigh() {
        guard let pid = webProcess, let usage = ProcessUsage(pid) else { return }
        let now = mach_absolute_time()
        if let last = meter.last, last.pid == pid, now > last.at {
            readings.cpu = Double(usage.cpu - min(usage.cpu, last.cpu)) / Double(now - last.at) * 100
        }
        meter.last = (pid, usage.cpu, now)
        readings.memory = Int(usage.bytes)
    }

    /// The readings for `kelp browser info`, weighed twice a moment apart: CPU is what was used between two readings.
    func weighed() async throws -> [String: JSONValue] {
        weigh()
        try await Task.sleep(for: .milliseconds(200))
        weigh()
        return readings.said.map { ["runs": .string($0)] } ?? [:]
    }

    /// Has the page count its frames all the time (the card is open) or only while it scrolls.
    private func countFrames(_ on: Bool) {
        web.evaluateJavaScript("window.__kelpCount && __kelpCount(\(on))", in: nil, in: Self.world)
    }

    /// Opens the card, or closes it.
    func showReadings() {
        if let card = meter.card, card.isShown { return card.performClose(nil) }
        countFrames(true)
        let card = Popover.make(Popover.host(PageCard(tab: self)))
        meter.card = card
        card.show(relativeTo: meter.button.bounds, of: meter.button, preferredEdge: .maxY)
        weighAgain()
    }

    /// Weighs the page while it is on screen, as its process announces nothing: every few seconds, and each second
    /// while the card is open.
    func weighAgain() {
        guard onScreen else { return meter.tick.cancel() }
        weigh()
        let open = meter.card?.isShown == true
        if !open, meter.card != nil {
            meter.card = nil
            countFrames(false)
        }
        meter.tick.after(open ? 1 : 5) { [weak self] in self?.weighAgain() }
    }

    static let readingsJS = """
        (() => { if (window.__kelpCount) return;
        const post = d => window.webkit.messageHandlers.\(PageMeter.handler).postMessage(d);
        const types = PerformanceObserver.supportedEntryTypes || [];
        const watch = (type, f, more) => {
          if (!types.includes(type)) return false;
          new PerformanceObserver(list => list.getEntries().forEach(f)).observe({type, buffered: true, ...more});
          return true;
        };
        watch('paint', e => { if (e.name === 'first-contentful-paint') post({drawn: 1}); });
        // The biggest thing on screen; before macOS 26.2 WebKit tells only of the first.
        watch('largest-contentful-paint', e => post({opens: e.startTime}))
          || watch('paint', e => { if (e.name === 'first-contentful-paint') post({opens: e.startTime}); });
        // The page's answer to a click or a key: until the next frame after it is drawn. WebKit times a person's; an
        // agent's is a DOM event, which it doesn't, so that one is timed here.
        let slowest = 0, hid = 0;
        const answered = ms => { if (ms > slowest) post({answers: slowest = ms}); };
        const acts = /^(pointer|mouse)(down|up)$|^click$|^key/;
        const timed = e => { if (acts.test(e.name)) answered(e.duration); };
        watch('event', timed, {durationThreshold: 16});
        watch('first-input', timed);
        addEventListener('click', e => {
          if (e.isTrusted || document.hidden) return;
          const from = performance.now(), was = hid;
          requestAnimationFrame(() => setTimeout(() => { if (hid === was) answered(performance.now() - from); }));
        }, true);
        // Frames are counted while the page scrolls, or always while Kelp's card is open, a second at a time.
        let always = false, until = 0, from = null, frames = 0, counting = false;
        const frame = now => {
          if (from === null) { from = now; frames = 0; } else frames++;
          const span = now - from, more = always || performance.now() < until;
          if (span >= 1000 || !more && span >= 300) { post({moves: frames * 1000 / span}); from = now; frames = 0; }
          if (more) requestAnimationFrame(frame); else counting = false;
        };
        const count = () => { if (counting) return; counting = true; from = null; requestAnimationFrame(frame); };
        addEventListener('scroll', () => { until = performance.now() + 150; count(); }, {capture: true, passive: true});
        document.addEventListener('visibilitychange', () => { hid++; from = null; });   // no frames while out of sight
        window.__kelpCount = on => { always = on; if (on) count(); };
        })();
        """
}
