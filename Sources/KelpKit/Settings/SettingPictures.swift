import Core
import DesignKit
import SwiftUI

/// Shows choices about how something looks as what they look like: a small drawing per option, picked like a theme,
/// instead of its name in a menu (`SettingSpec.look`). The value written is the option, as from the menu.
/// Each option is a tile with its drawing and its name under it, and the chosen one is ringed in the accent colour.
/// Tiles are five to a row whatever their number, so they are one size across the page (the agents in the welcome
/// too). Two or three sit beside the row's title (`beside`), as Dia's Tab layout does.
struct PictureGrid: View {
    let key: String
    /// The setting's title, which VoiceOver reads for the tiles as a group: alone, a tile said "Large, button".
    let name: String
    let options: [String]
    @Binding var selection: String
    let label: (String) -> String
    /// Draws an option for whoever shows the grid (the welcome's agents). With nil, the setting's own drawing is used.
    var art: ((String) -> AnyView)?
    /// The title the tiles sit beside, in the grid's last columns, in place of a grid under it.
    var beside: AnyView?
    @Environment(AppModel.self) private var app
    /// The tiles per row, also used by the theme gallery, where Kelp's five themes fill one row.
    static let columns = 5
    /// How many tiles fit beside a title.
    static let inRow = 3

    var body: some View {
        Group {
            if let beside {
                TileRow {
                    beside
                    tiles
                }
            } else {
                TileGrid { tiles }
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel(name)
    }

    private var tiles: some View {
        ForEach(options, id: \.self) { choice in
            PictureTile(name: label(choice), on: choice == selection, pick: { selection = choice }) {
                Group {
                    if let art { art(choice) } else { PictureArt(key: key, option: choice) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .fillHover))
            }
        }
    }
}

/// Lays out tiles five to a row at one spacing, for the theme gallery and for every picture setting.
struct TileGrid<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: Metrics.inset), count: PictureGrid.columns),
            spacing: Metrics.inset
        ) { content }
    }

    /// A column's width in a grid `width` wide.
    static func column(_ width: CGFloat) -> CGFloat {
        max(0, (width - CGFloat(PictureGrid.columns - 1) * Metrics.inset) / CGFloat(PictureGrid.columns))
    }
}

/// A title, then tiles at its right in a `TileGrid`'s last columns, so they line up with the grids above and below:
/// the first view is the title, at the top left, in the columns the tiles leave.
struct TileRow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        let (title, tiles) = sizes(width, subviews)
        let heights = zip(subviews, [title] + tiles).map { $0.sizeThatFits($1).height }
        return CGSize(width: width, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (title, tiles) = sizes(bounds.width, subviews)
        subviews.first?.place(at: bounds.origin, proposal: title)
        var x = bounds.maxX
        for (tile, size) in zip(subviews.dropFirst(), tiles).reversed() {
            x -= size.width ?? 0
            tile.place(at: CGPoint(x: x, y: bounds.minY), proposal: size)
            x -= Metrics.inset
        }
    }

    /// What the title and each tile are offered in a row `width` wide.
    private func sizes(_ width: CGFloat, _ subviews: Subviews) -> (ProposedViewSize, [ProposedViewSize]) {
        let column = TileGrid<EmptyView>.column(width), count = CGFloat(max(subviews.count - 1, 0))
        let title = ProposedViewSize(width: max(0, width - count * (column + Metrics.inset)), height: nil)
        return (title, Array(repeating: ProposedViewSize(width: column, height: nil), count: subviews.count - 1))
    }
}

/// One choice, with its picture at the shared tile height and its name under it in the system font. A click picks it.
struct PictureTile<Art: View>: View {
    let name: String
    let on: Bool
    let pick: () -> Void
    @ViewBuilder let art: Art
    /// The tile height, the same for themes and pictures, so a page of them is one grid.
    static var height: CGFloat { 64 }

    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: Metrics.gap) {
                art.frame(height: Self.height)
                    .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
                    .cardEdge(selected: on)
                Text(name).font(.ui(TextSize.caption)).fontWeight(on ? .medium : .regular).foregroundStyle(
                    on ? .primary : .secondary
                ).lineLimit(1)
            }
        }
        .buttonStyle(PointerCardStyle())
        .accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The drawing of one option, such as a sidebar row, the Dock, or a cursor. It is schematic on purpose: lines stand for
/// text, so the picture says the same in every language.
struct PictureArt: View {
    let key: String, option: String
    @Environment(AppModel.self) private var app

    var body: some View {
        if let draw = Self.drawings[key] {
            draw(self)
        } else {
            // A built-in's own setting, drawn by it.
            app.extensions.specs[key]?.choices?.picture?(option)
        }
    }

    /// The shell's own drawings, by setting.
    static let drawings: [String: @MainActor (PictureArt) -> AnyView] = [
        SettingKeys.textSize.key: { AnyView($0.textSize) },
        SettingKeys.tabWidth.key: { AnyView($0.tabs) },
        SettingKeys.tabHeight.key: { AnyView($0.tabBand($0.option == "compact" ? 16 : 20)) },
        SettingKeys.rowHeight.key: { AnyView($0.rows(["compact": 24, "regular": 28, "large": 32][$0.option] ?? 28)) },
        SettingKeys.agentDetail.key: { AnyView($0.agentRow) },
        SettingKeys.projectColor.key: { AnyView($0.projectRow) },
        SettingKeys.serverLook.key: { AnyView($0.serverRow) }
    ]

    private static let pink = Color(nsColor: .systemPink)
    /// Returns a font for text drawn into a picture at a fixed size. The Text size picture shows each size itself, so
    /// it mustn't follow the setting.
    static func drawn(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        .system(size: size, weight: weight, design: design)
    }

    private func row<Content: View>(
        height: CGFloat, fill: Color = Color.primary.opacity(0.08), @ViewBuilder _ content: () -> Content
    ) -> some View {
        HStack(spacing: 5) { content() }
            .padding(.horizontal, 6).frame(maxWidth: .infinity, alignment: .leading).frame(height: height)
            .background(fill, in: RoundedRectangle(cornerRadius: Metrics.radiusXS, style: .continuous))
    }

    private func line(_ width: CGFloat, _ color: Color = Color.primary.opacity(0.45)) -> some View {
        Capsule().fill(color).frame(width: width, height: 3)
    }

    /// Two rows with their text scaled as Text size scales the chrome's text (1, 1.15, 1.3).
    private var textSize: some View {
        let scale: CGFloat = ["large": 1.15, "larger": 1.3][option] ?? 1
        return VStack(spacing: 3) {
            row(height: 15 * scale) {
                Text(verbatim: "Kelp").font(Self.drawn(10, weight: .semibold)).scaleEffect(scale, anchor: .leading)
            }
            row(height: 15 * scale) {
                Circle().fill(Color.secondary).frame(width: 5, height: 5)   // a chat's mark, grey as in the sidebar
                Text(verbatim: "Claude").font(Self.drawn(10)).scaleEffect(scale, anchor: .leading)
            }
        }
        .padding(.horizontal, 12)
    }

    /// A strip of tabs: two wide ones, four narrow ones, or three that narrowed as more came.
    private var tabs: some View {
        let (count, width): (Int, CGFloat) = ["regular": (2, 44), "compact": (4, 22)][option] ?? (3, 30)
        return HStack(spacing: 2) {
            ForEach(0..<count, id: \.self) { index in
                HStack(spacing: 3) {
                    Circle().fill(Color.primary.opacity(0.45)).frame(width: 5, height: 5)
                    line(width - 14)
                }
                .padding(.horizontal, 4).frame(width: width, height: 14, alignment: .leading)
                .background(Color.primary.opacity(index == 0 ? 0.14 : 0.06), in: Capsule())
            }
        }
        .padding(.horizontal, 12).frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The tab strip at half its height over a pane's first lines, showing that a lower strip leaves the pane more.
    private func tabBand(_ band: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { index in
                    Capsule().fill(Color.primary.opacity(index == 0 ? 0.14 : 0.06)).frame(width: 30, height: band - 6)
                }
            }
            .frame(height: band)
            Rectangle().fill(Color.primary.opacity(0.15)).frame(height: 1)
            ForEach(0..<3, id: \.self) { _ in line(50, Color.primary.opacity(0.25)) }
        }
        .padding(.horizontal, 12).padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Three rows at the sidebar's own heights, halved.
    private func rows(_ points: CGFloat) -> some View {
        VStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                row(height: points / 2) {
                    if index > 0 { Circle().fill(Color.textGreen).frame(width: 4, height: 4) }
                    line(index == 0 ? 22 : 34)
                }
            }
        }
        .padding(.horizontal, 12)
    }

    /// An agent's row and, when the option shows one, its second line: the question (amber) or what it's doing.
    private var agentRow: some View {
        row(height: option == "never" ? 18 : 28) {
            Circle().fill(Color.textOrange).frame(width: 5, height: 5)
            VStack(alignment: .leading, spacing: 4) {
                line(36)
                if option != "never" {
                    line(
                        option == "needsYou" ? 48 : 40, option == "needsYou" ? .textOrange : Color.primary.opacity(0.25)
                    )
                }
            }
        }
        .padding(.horizontal, 12)
    }

    private var projectRow: some View {
        Group {
            if option == "card" {
                row(height: 20, fill: Self.pink.opacity(0.22)) { line(40) }
                    .overlay(alignment: .leading) { Rectangle().fill(Self.pink).frame(width: 3) }
                    .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusXS, style: .continuous))
            } else {
                row(height: 20) {
                    RoundedRectangle(cornerRadius: Metrics.radiusXS / 2, style: .continuous).fill(Self.pink).frame(
                        width: 10, height: 10)
                    line(40)
                }
            }
        }
        .padding(.horizontal, 12)
    }

    /// A server's row as its card marks it: stripes under the whole row, sparser stripes in an outline, stripes by the
    /// icon only, or stripes on its plate.
    private var serverRow: some View {
        let stripes = Stripes(side: option == "sparse" ? 7 : 5)
        let shape = RoundedRectangle(cornerRadius: Metrics.radiusXS, style: .continuous)
        return row(height: 20, fill: option == "stripes" || option == "sparse" ? .clear : Color.primary.opacity(0.05)) {
            Image(systemName: "server.rack").font(Self.drawn(8, weight: .medium)).foregroundStyle(.secondary).frame(
                width: 12, height: 12
            )
            .background {
                if option == "icon" {
                    stripes.frame(width: 15, height: 15).overlay(shape.stroke(Color.primary.opacity(0.15)))
                }
            }
            line(30)
            Spacer(minLength: 0)
            line(14, Color.primary.opacity(0.25))
        }
        .background {
            switch option {
            case "stripes", "sparse": stripes.clipShape(shape)
            case "fade":
                stripes.clipShape(shape)
                    .mask(
                        LinearGradient(
                            stops: [.init(color: .black, location: 0.12), .init(color: .clear, location: 0.5)],
                            startPoint: .leading, endPoint: .trailing))
            default: EmptyView()
            }
        }
        .overlay { if option == "sparse" { shape.stroke(Color.primary.opacity(0.15)) } }
        .padding(.horizontal, 12)
    }
}

/// A cursor style, drawn in the terminal's own colors like the sample above it.
struct CursorPicture: View {
    let option: String
    @Environment(AppModel.self) private var app

    var body: some View {
        let ink = app.themes.shown?.terminal.flatMap { NSColor(hex: $0.foreground) }.map(Color.init) ?? .white
        return HStack(spacing: 1) {
            Text(verbatim: "❯ ls").font(PictureArt.drawn(12, design: .monospaced)).foregroundStyle(ink)
            Group {
                switch option {
                case "bar": Rectangle().frame(width: 2, height: 15)
                case "underline": Rectangle().frame(width: 8, height: 2).frame(height: 15, alignment: .bottom)
                default: Rectangle().frame(width: 8, height: 15)
                }
            }
            .foregroundStyle(ink.opacity(0.9))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: app.themes.terminalBackground))
    }
}

/// Settings › Appearance › Inspector › Panels. It shows each panel's icon with a switch, in the inspector's order. It
/// is the same list as the icons' right-click menu, and settings.json keeps the hidden ones
/// (`workbench.inspector.hiddenPanels`).
struct InspectorPanelsRow: View {
    let title: AnyView
    @Environment(AppModel.self) private var app

    var body: some View {
        let settings = app.settings
        let hidden = Set(settings[SettingKeys.hiddenPanels] ?? [])
        let order = settings[SettingKeys.panelOrder]
        let panels = app.extensions.all.panels.enumerated()
            .sorted {
                (order.firstIndex(of: $0.element.id) ?? .max, $0.offset) < (
                    order.firstIndex(of: $1.element.id) ?? .max, $1.offset
                )
            }
            .map(\.element)
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            title
            ForEach(panels, id: \.id) { panel in
                Toggle(
                    isOn: Binding(
                        get: { !hidden.contains(panel.id) },
                        set: { on in
                            var next = hidden
                            if on { next.remove(panel.id) } else { next.insert(panel.id) }
                            // At least one icon stays, because an inspector without icons has no way back but here.
                            guard next.count < panels.count else { return }
                            let kept = panels.map(\.id).filter(next.contains)
                            settings.set(SettingKeys.hiddenPanels, kept.isEmpty ? nil : kept)
                        })
                ) {
                    Label {
                        Text(loc(panel.title))
                    } icon: {
                        SymbolIcon(panel.icon)
                    }
                }
            }
        }
        .padding(.vertical, Metrics.lineGap)
    }
}

/// Thin diagonal lines `side` apart, as a server's card draws them (ProjectCard.stripes).
private struct Stripes: View {
    let side: CGFloat
    var body: some View {
        Canvas { context, size in
            var path = Path()
            var start = -size.height
            while start < size.width {
                path.move(to: CGPoint(x: start, y: size.height))
                path.addLine(to: CGPoint(x: start + size.height, y: 0))
                start += side
            }
            context.stroke(path, with: .color(.primary.opacity(0.18)), lineWidth: 1)
        }
    }
}
