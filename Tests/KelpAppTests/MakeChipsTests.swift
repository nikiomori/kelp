import AppKit
import DesignKit
import Testing

@testable import KelpKit

extension OneAtATime {
    /// Make's chips at the foot of the start page's field, after a "Make" caption: each keeps its whole width, a gap
    /// from the next, and stays as far in from the field's edges as the text above. When they wrap, they take the
    /// fewest rows they can, shared out evenly, so no chip ends alone on a row, and the field grows to hold them. At
    /// the start page's width, a narrower one, Larger text, and a wide field where one row holds them all.
    @Test(
        arguments: [(nil, 460, false), (nil, 300, false), ("larger", 460, false), (nil, 1000, true)]
            as [(String?, CGFloat, Bool)])
    func makeChipsWrapEvenlyInsideTheField(textSize: String?, width: CGFloat, oneRow: Bool) {
        TextSize.apply(textSize)
        defer { TextSize.apply(nil) }
        let make = MakeChips { _ in }
        let field = StartView.field(NSView(), make)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        field.layoutSubtreeIfNeeded()
        let frames = make.chips.map { field.convert($0.frame, from: make) }
        let right = width - Metrics.inset
        for (chip, frame) in zip(make.chips, frames) {
            #expect(frame.width == chip.intrinsicContentSize.width, "\(chip.title)")
            // As tall as the page's other worded plates (Choose Branch…, Start in …).
            #expect(frame.height == TextButton("Choose Branch…").fittingSize.height, "\(chip.title)")
            #expect(frame.minX >= Metrics.inset && frame.maxX <= right, "\(chip.title) at \(frame)")
        }
        // The caption leads the first row, on its line.
        let items = [make.caption as NSView] + make.chips
        let placed = items.map(\.frame)
        #expect(placed[0].minX == 0 && abs(placed[0].midY - placed[1].midY) <= 0.5)
        // In order, top down, a gap apart.
        var rows: [[NSRect]] = []
        for (index, frame) in placed.enumerated() {
            if index > 0, abs(frame.midY - placed[index - 1].midY) <= 0.5 {
                #expect(frame.minX == placed[index - 1].maxX + Metrics.gap)
                rows[rows.count - 1].append(frame)
            } else {
                #expect(frame.minX == 0)
                if let last = rows.last?.map(\.maxY).max() { #expect(frame.minY >= last + Metrics.gap - 0.5) }
                rows.append([frame])
            }
        }
        #expect((rows.count == 1) == oneRow)
        // Evenly: no chip alone on a row, and no fewer rows would hold them all.
        #expect(rows.allSatisfy { $0.count > 1 }, "\(rows.map(\.count))")
        let line = items.map(\.fittingSize.width).reduce(0, +) + CGFloat(items.count - 1) * Metrics.gap
        #expect(rows.count == 1 || line > make.bounds.width * CGFloat(rows.count - 1))
        let foot = field.convert(make.bounds, from: make)
        #expect(frames.allSatisfy { foot.contains($0) } && field.bounds.contains(foot))
    }

    /// The even share as a table: widths of items laid in rows, the fewest rows that hold them, the last row never one
    /// alone when another row could give it a neighbour.
    @Test func makeChipsShareTheirRowsEvenly() {
        let rows: [(widths: [CGFloat], width: CGFloat, counts: [Int])] = [
            ([40, 40, 40, 40, 40], 1000, [5]),
            ([40, 40, 40, 40, 40], 150, [3, 2]),   // greedy: 3, 2
            ([40, 40, 40, 40, 100], 230, [3, 2]),   // greedy: 4, 1
            ([30, 30, 30, 30, 30, 30, 30, 30, 90], 370, [5, 4])   // greedy: 8, 1
        ]
        for row in rows {
            #expect(MakeChips.rows(row.widths, in: row.width).map(\.count) == row.counts, "\(row)")
        }
    }
}
