import SwiftUI

extension View {
    /// A field of a SwiftUI sheet's `.formStyle(.columns)` form, its `name` right-aligned in a column of `formLabel`, as
    /// `SheetForm`'s fields are. A column as wide as its longest name moved every field when a row with a longer one
    /// came or went (Repeat's Hourly brings "At minute"). A longer name wraps.
    public func formField(_ name: Text) -> some View {
        LabeledContent {
            labelsHidden()
        } label: {
            name.frame(width: Metrics.formLabel, alignment: .trailing).multilineTextAlignment(.trailing)
        }
    }
}
