// A plan limit's bar and the details popover under the usage foot.
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

extension UsageView {
    /// A bar for how full a limit is, which can't be mistaken for the "working" spinner. It turns orange from 70 % and
    /// red from 90 %. `pace` adds a tick where an even pace would have the bar now. The tick sticks out of the bar on
    /// both sides, so it shows on the fill as well as on the track.
    struct Bar: View {
        private static let barNarrowest: CGFloat = 48   // a bar, not a dot, when the text beside it is long
        let used: Double
        var pace: Double?
        var height: CGFloat = 3
        var body: some View {
            GeometryReader { geometry in
                let width = geometry.size.width
                MeterBar(share: used, tint: MeterBar.tint(used), height: height)
                    // The tick is an overlay, so the taller tick doesn't make the bar thicker than one without it.
                    // It sits on whole points, so it's one sharp line. Flattening the bar to cut a gap round the tick
                    // lost the popover's vibrancy (the track went black).
                    .overlay(alignment: .leading) {
                        if let pace {
                            Rectangle().fill(.primary).frame(width: 1, height: height + 4).offset(
                                x: (width * pace).rounded())
                        }
                    }
            }
            .frame(minWidth: Self.barNarrowest, maxWidth: .infinity)
            .frame(height: height)
        }
    }
}
