import AppKit
import DesignKit
import ImageIO
import UniformTypeIdentifiers

/// How a motion page is exported: as an MP4, a looping GIF, or a MOV in ProRes 4444 whose background is transparent
/// (for titles over another video), at 24, 30 or 60 frames a second, at the stage's size or twice it (4K for a 1080p
/// stage), an MP4 at a quality. A GIF plays at 30 at most.
struct MotionExport: Equatable {
    enum Format: String, CaseIterable { case mp4, gif, mov }
    /// An MP4's bits: as the encoder likes, or fewer for a smaller file.
    enum Quality: String, CaseIterable { case best, good, small }
    var format = Format.mp4, fps = 30.0, scale = 1.0, quality = Quality.best
    /// The work area, when one is set, and whether the video is only that.
    var range: ClosedRange<Double>?, onlyRange = false
    /// A GIF that plays once rather than again and again; the second whose frame opens the video, as its cover (what
    /// a messenger shows before it plays), in place of its first.
    var once = false, cover: Double?

    var type: UTType { format == .gif ? .gif : format == .mov ? .quickTimeMovie : .mpeg4Movie }
    /// The frames a second the file is made at.
    var rate: Double { format == .gif ? min(fps, 30) : fps }
    static let rates: [Double] = [24, 30, 60]
}

/// The popover under Export Video: the format, the frame rate and the size, each a row of segments, and Export….
@MainActor
final class MotionExportPopover: NSObject {
    private let popover = NSPopover()
    private var options: MotionExport
    private let stage: (width: Int, height: Int)
    private let format = CapsuleSegments(labels: ["MP4", "GIF", "MOV"], name: String(localized: "Format"))
    private let quality = CapsuleSegments(
        labels: [String(localized: "Best"), String(localized: "Good"), String(localized: "Small File")],
        name: String(localized: "Quality"))
    private let movNote = NSTextField.label(
        String(localized: "ProRes 4444 · transparent background"), font: .ui(TextSize.caption),
        color: .secondaryLabelColor)
    /// The exports made from this page, newest first, shown under the options.
    private let recent: [MotionExports.Item]
    private let rate = CapsuleSegments(
        labels: MotionExport.rates.map { "\(Int($0))" }, name: String(localized: "Frame Rate"))
    private let size: CapsuleSegments
    private let onlyRange = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let loops = CapsuleSegments(
        labels: [String(localized: "Forever"), String(localized: "Once")], name: String(localized: "GIF Plays"))
    private let cover = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    /// Each part's name over its choices, so a part that doesn't apply to the format goes with its name.
    private var names: [ObjectIdentifier: NSTextField] = [:]
    private let go: (MotionExport) -> Void
    /// The second shown now, which Cover takes; and Save Frame as PNG…, which saves it.
    var now = 0.0, onSaveFrame: (() -> Void)?

    init(
        _ options: MotionExport, stage: (width: Int, height: Int), recent: [MotionExports.Item],
        go: @escaping (MotionExport) -> Void
    ) {
        self.options = options
        self.recent = recent
        self.stage = stage
        self.go = go
        size = CapsuleSegments(
            labels: [1, 2].map { "\(stage.width * $0) × \(stage.height * $0)" }, name: String(localized: "Size"))
        super.init()
    }

    func show(below view: NSView) {
        format.selectedSegment = MotionExport.Format.allCases.firstIndex(of: options.format) ?? 0
        rate.selectedSegment = MotionExport.rates.firstIndex(of: options.fps) ?? 1
        size.selectedSegment = options.scale == 2 ? 1 : 0
        quality.selectedSegment = MotionExport.Quality.allCases.firstIndex(of: options.quality) ?? 0
        loops.selectedSegment = options.once ? 1 : 0
        for control in [format, rate, size, quality, loops] {
            control.target = self
            control.action = #selector(changed)
        }
        // As the system's popovers have it: each part's name over its choices, and one main button.
        var parts: [NSView] = []
        for (name, control) in [
            (String(localized: "Format"), format), (String(localized: "Frame Rate"), rate),
            (String(localized: "Size"), size), (String(localized: "Quality"), quality),
            (String(localized: "GIF Plays"), loops)
        ] {
            control.controlSize = .small
            let label = NSTextField.label(
                name, font: .ui(TextSize.caption, weight: .semibold), color: .secondaryLabelColor)
            parts.append(label)
            parts.append(control)
            names[ObjectIdentifier(control)] = label
        }
        showParts()
        let export = NSButton(title: String(localized: "Export…"), target: self, action: #selector(go(_:)))
        export.keyEquivalent = "\r"
        export.controlSize = .regular
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let still = NSButton(title: String(localized: "Frame as PNG…"), target: self, action: #selector(saveFrame))
        let foot = NSStackView(views: [still, spacer, export])   // the main button at the trailing edge
        if let range = options.range {
            onlyRange.title = String(
                format: String(localized: "Only the work area (%.1f–%.1f s)"), range.lowerBound, range.upperBound)
            onlyRange.state = options.onlyRange ? .on : .off
            onlyRange.target = self
            onlyRange.action = #selector(changed)
            parts += [onlyRange]
        }
        cover.title = String(format: String(localized: "Use the frame at %.2f s as the cover"), now)
        cover.state = options.cover != nil ? .on : .off
        cover.target = self
        cover.action = #selector(changed)
        parts += [cover]
        parts.insert(movNote, at: 2)
        let list = MotionExports.list(recent)
        let stack = NSStackView(views: parts + [foot] + list)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Metrics.gapWide
        for view in parts where view is NSTextField && view !== movNote {
            stack.setCustomSpacing(Metrics.gapTight, after: view)
        }
        stack.setCustomSpacing(Metrics.gapTight, after: format)
        stack.setCustomSpacing(Metrics.inset, after: parts.last ?? size)
        stack.edgeInsets = NSEdgeInsets(
            top: Metrics.inset, left: Metrics.inset, bottom: Metrics.inset, right: Metrics.inset)
        foot.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * Metrics.inset).isActive = true
        stack.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        let controller = NSViewController()
        controller.view = stack
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = !Motion.reduced
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
    }

    /// Only the parts the format has: Quality for an MP4, Plays for a GIF, the note for a MOV.
    private func showParts() {
        movNote.isHidden = options.format != .mov
        for (control, shown) in [(quality, options.format == .mp4), (loops, options.format == .gif)] {
            control.isHidden = !shown
            names[ObjectIdentifier(control)]?.isHidden = !shown
        }
        if let stack = popover.contentViewController?.view { popover.contentSize = stack.fittingSize }
    }

    /// The popover's width, as the system's are.
    static let width = Metrics.popoverWidth

    @objc private func saveFrame() {
        popover.performClose(nil)
        onSaveFrame?()
    }

    @objc private func go(_ sender: Any?) {
        popover.performClose(nil)
        go(options)
    }

    @objc private func changed() {
        options.format = MotionExport.Format.allCases[max(format.selectedSegment, 0)]
        options.quality = MotionExport.Quality.allCases[max(quality.selectedSegment, 0)]
        showParts()
        options.fps = MotionExport.rates[max(rate.selectedSegment, 0)]
        options.scale = size.selectedSegment == 1 ? 2 : 1
        options.onlyRange = onlyRange.state == .on
        options.once = loops.selectedSegment == 1
        options.cover = cover.state == .on ? now : nil
    }
}

/// Writes frames given one at a time as a GIF that loops, each shown for one frame of `fps`.
final class MotionGIF {
    private let file: CGImageDestination
    private let fps: Double
    private var added = 0

    init(_ url: URL, frames: Int, fps: Double, once: Bool = false) throws {
        guard let made = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        file = made
        self.fps = fps
        // Again and again is a loop count of 0; once is no loop count at all.
        if !once {
            let loops = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]]
            CGImageDestinationSetProperties(file, loops as CFDictionary)
        }
    }

    func add(_ image: CGImage) {
        // A GIF's delays are whole hundredths of a second: each frame ends at its own time rounded, so 30 fps is
        // 3, 3, 4… and the whole lasts as long as asked.
        added += 1
        let end = { (n: Int) in (Double(n) * 100 / self.fps).rounded() }
        let delay = (end(added) - end(added - 1)) / 100
        let frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]]
        CGImageDestinationAddImage(file, image, frame as CFDictionary)
    }

    func finish() throws {
        guard CGImageDestinationFinalize(file) else { throw CocoaError(.fileWriteUnknown) }
    }
}
