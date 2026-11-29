import AppKit
import DesignKit

/// Quick Open comes and goes as every floating panel does (`floatIn`, `floatAway`): it grows about its top, under the
/// Search pill, as it fades in, and shrinks a little as it fades out.
extension QuickOpen {
    /// Fades the panel away. What was chosen happens at once, without waiting for this; opening the panel again
    /// meanwhile turns it back (`present`).
    func hide() { panel.floatAway() }
}
