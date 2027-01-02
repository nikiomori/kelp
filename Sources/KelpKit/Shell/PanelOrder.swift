import Core

@MainActor
extension PanelSpec {
    /// The registry's panels in the icon row's order: as the user dragged them, and the ones the saved order doesn't
    /// name yet after those, in the registry's order. The web pages' tabs come first until they are dragged.
    @_spi(Window) public static func ordered(_ app: AppModel) -> [PanelSpec] {
        let order = app.settings[SettingKeys.panelOrder]
        func rank(_ entry: (offset: Int, element: PanelSpec)) -> (Int, Int) {
            let unnamed = entry.element.role == .pages ? -1 : Int.max
            return (order.firstIndex(of: entry.element.id) ?? unnamed, entry.offset)
        }
        return app.extensions.all.panels.enumerated().sorted { rank($0) < rank($1) }.map(\.element)
    }

    /// The panels that have an icon in the row, in its order. The View menu lists and numbers these, so ⌥⌘1 is the
    /// row's first icon whatever the user dragged or hid.
    @_spi(Window) public static func shown(_ app: AppModel) -> [PanelSpec] {
        let hidden = Set(app.settings[SettingKeys.hiddenPanels] ?? [])
        return ordered(app).filter { !hidden.contains($0.id) }
    }
}
