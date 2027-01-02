import AppKit
import DesignKit

/// A chat's name that, squeezed, shows as many whole words as its room holds (`TitleWords`) instead of being cut with
/// "…", on its tab and its sidebar row. It asks for the width of the whole name. The words that go fade where they
/// stood and blur while the rest slide into their place (`play`).
@_spi(Window) open class WordsLabel: NSTextField {
    /// The whole name while the field shows it by words; nil while it shows `stringValue`, cut with "…".
    package private(set) var whole: String?
    /// Called once the words shown changed, for what lies over them (the line under them, the working light).
    package var onWords: (() -> Void)?
    /// The pictures of the words while they move (`play`).
    private var moving: CALayer?

    public override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        if let whole { size.width = width(of: whole) }
        return size
    }
    open override var font: NSFont? {
        didSet {
            guard font != oldValue else { return }   // a tab sets it at every update, and fitting measures each form
            fitWords(animated: false)
            refitShimmer()
        }
    }

    /// The working light fits the ground. A row or a tab learns of a new look before its name does, and fitted it to
    /// the old one.
    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refitShimmer()
    }

    /// How wide the field is with `text` in it, in `font` (the field's own by default).
    func width(of text: String, in font: NSFont? = nil) -> CGFloat {
        guard let copy = cell?.copy() as? NSCell else { return 0 }
        if let font { copy.font = font }
        copy.stringValue = text
        return ceil(copy.cellSize.width)
    }

    /// Shows `title` by whole words, or, with nil, `stringValue` as it is set.
    package func showWords(_ title: String?) {
        guard title != whole else { return }
        stop()
        whole = title
        if let title { stringValue = title }
        fitWords(animated: false)
    }

    /// Shows as many of the title's words as fit, after the field or its font changed size.
    func fitWords(animated: Bool) {
        guard let whole, !isEditable else { return }
        let room = bounds.width
        let shown = room > 0 ? TitleWords.short(whole) { width(of: $0) <= room } : whole
        guard shown != stringValue else { return }
        let was = stringValue
        stringValue = shown
        onWords?()
        if animated { play(from: was, to: shown) }
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let was = frame.width
        super.setFrameSize(newSize)
        if newSize.width != was { fitWords(animated: was > 0) }
    }

    /// The words that went fade where they stood and blur, words that came back come in the same way reversed, and the
    /// rest slide to where they stand now, over `Motion.words`. They are pictures laid over the field, which shows
    /// nothing until they're done.
    private func play(from was: String, to now: String) {
        stop()
        guard !Motion.reduced, window?.isVisible == true, let parent = superview else { return }
        wantsLayer = true   // to hide its own words while the pictures move
        guard let layer else { return }
        parent.wantsLayer = true
        parent.layerUsesCoreImageFilters = true   // for the blur
        guard let host = parent.layer else { return }
        let old = Self.words(was), new = Self.words(now)
        let change = new.map(\.text).difference(from: old.map(\.text))
        let gone = Self.offsets(change.removals), came = Self.offsets(change.insertions)
        let stayed = zip(old.indices.filter { !gone.contains($0) }, new.indices.filter { !came.contains($0) })
        let group = CALayer()
        group.name = Self.wordsMoving
        group.frame = layer.frame
        group.masksToBounds = true
        group.zPosition = 1
        group.opacity = layer.mask == nil ? 1 : Float(shimmerRest)   // the working light's rest
        CATransaction.still {
            CATransaction.setCompletionBlock { [weak self, weak group] in
                MainActor.assumeIsolated {   // Core Animation runs it on the main thread
                    guard let self, let group, self.moving === group else { return }
                    self.stop()
                }
            }
            for (from, to) in stayed {
                let part = picture(was, old[from].range)
                part.transform = CATransform3DMakeTranslation(shift(old[from], in: was, to: new[to], in: now), 0, 0)
                part.add(Self.slide(to: part.transform), forKey: "words")
                group.addSublayer(part)
            }
            for index in gone {
                let part = picture(was, old[index].range)
                part.opacity = 0
                part.add(Self.fade(out: true), forKey: "words")
                group.addSublayer(part)
            }
            for index in came {
                let part = picture(now, new[index].range)
                part.add(Self.fade(out: false), forKey: "words")
                group.addSublayer(part)
            }
            host.addSublayer(group)
            layer.opacity = 0
        }
        moving = group
    }

    /// Puts the words that move away and shows the field's own.
    private func stop() {
        guard let moving else { return }
        self.moving = nil
        CATransaction.still {
            moving.removeFromSuperlayer()
            layer?.opacity = 1
        }
    }

    /// How far a word moves: from where it starts in `was` to where it starts in `now`.
    private func shift(_ from: Word, in was: String, to: Word, in now: String) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [.font: font ?? .ui(TextSize.row)]
        let start = { (text: String, word: Word) in
            NSAttributedString(string: String(text[..<word.range.lowerBound]), attributes: attributes).size().width
        }
        return start(now, to) - start(was, from)
    }

    /// A picture as big as the field of `text` with only `range` drawn, in the field's colour and font.
    private func picture(_ text: String, _ range: Range<String.Index>) -> CALayer {
        let part = CALayer()
        guard let copy = cell?.copy() as? NSCell else { return part }
        let words = NSMutableAttributedString(
            string: text, attributes: [.font: font ?? .ui(TextSize.row), .foregroundColor: NSColor.clear])
        words.addAttribute(.foregroundColor, value: textColor ?? .labelColor, range: NSRange(range, in: text))
        copy.attributedStringValue = words
        copy.lineBreakMode = .byClipping
        let size = NSSize(width: max(bounds.width, ceil(copy.cellSize.width)), height: bounds.height)
        let scale = window?.backingScaleFactor ?? 2
        effectiveAppearance.performAsCurrentDrawingAppearance {   // a system colour takes the field's look
            let image = NSImage(size: size, flipped: isFlipped) { rect in
                copy.drawInterior(withFrame: rect, in: self)
                return true
            }
            part.contents = image.layerContents(forContentsScale: scale)
        }
        part.contentsScale = scale
        part.frame = CGRect(origin: .zero, size: size)
        part.filters = Self.blur().map { [$0] }
        return part
    }

    /// The name of the layer that holds the moving words.
    static let wordsMoving = "words"

    private struct Word {
        let text: Substring
        let range: Range<String.Index>
    }
    private static func words(_ text: String) -> [Word] {
        text.split(separator: " ").map { Word(text: $0, range: $0.startIndex..<$0.endIndex) }
    }

    private static func offsets(_ changes: [CollectionDifference<Substring>.Change]) -> Set<Int> {
        Set(
            changes.map { change in
                switch change {
                case .insert(let offset, _, _), .remove(let offset, _, _): offset
                }
            })
    }

    private static func blur() -> CIFilter? {
        let blur = CIFilter(name: "CIGaussianBlur")
        blur?.name = "blur"
        blur?.setValue(0, forKey: kCIInputRadiusKey)
        return blur
    }
    private static func slide(to end: CATransform3D) -> CABasicAnimation {
        let slide = CABasicAnimation(keyPath: "transform")
        slide.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
        slide.toValue = NSValue(caTransform3D: end)
        slide.duration = Motion.words
        slide.timingFunction = Motion.soft
        return slide
    }
    private static func fade(out: Bool) -> CAAnimationGroup {
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = out ? 1 : 0
        opacity.toValue = out ? 0 : 1
        let blur = CABasicAnimation(keyPath: "filters.blur.inputRadius")
        blur.fromValue = out ? 0 : Motion.wordBlur
        blur.toValue = out ? Motion.wordBlur : 0
        let fade = CAAnimationGroup()
        fade.animations = [opacity, blur]
        fade.duration = Motion.words
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        return fade
    }
}
