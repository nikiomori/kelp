import Core
import DesignKit
import SwiftUI

/// Settings › Profiles' Icon row: the profile's mark, in its colour, on a button that opens the picker
/// (`ProfileIconPicker`). One row for the colour and the icon, saying where they show.
struct ProfileIconRow: View {
    @Binding var profile: Profile
    @State private var picking = false

    var body: some View {
        LabeledContent {
            Button {
                picking = true
            } label: {
                Image(nsImage: profile.glyph).renderingMode(.template)
                    .foregroundStyle(Color(nsColor: profile.hue.color))
            }
            .accessibilityLabel(Text("Icon and Color"))
            .popover(isPresented: $picking, arrowEdge: .bottom) { ProfileIconPicker(profile: $profile) }
        } label: {
            Text("Icon")
            Text("Shown in the sidebar and the title bar.")
        }
    }
}

/// The colour dots (Automatic first, then a project's colours, as its Color menu has them) over the icons in their
/// groups (`Profile.icons`), and Initials to go back to letters. A pick applies at once; the popover stays open until a
/// click away, so a colour and an icon are picked in one go.
struct ProfileIconPicker: View {
    @Binding var profile: Profile

    /// What a press picks: a colour (nil, Automatic) or an icon (nil, Initials).
    enum Pick: Equatable {
        case color(ProjectColor?), icon(String?)
    }
    /// Writes `pick` to `profile`, keeping the other half of its look.
    static func apply(_ pick: Pick, to profile: inout Profile) {
        switch pick {
        case .color(let color): profile.color = color?.rawValue
        case .icon(let name): profile.symbol = name
        }
    }
    /// Whether `pick` is what `profile` shows now, which the picker marks: a colour it was given (none, Automatic),
    /// and its icon, an SF Symbol it was saved with read as the icon that took its place.
    static func isChosen(_ pick: Pick, in profile: Profile) -> Bool {
        switch pick {
        case .color(let color): profile.color.flatMap(ProjectColor.init) == color
        case .icon(let name): profile.icon == name
        }
    }
    private static let side = Metrics.control - Metrics.gapTight   // a colour's dot, as the Color menu's
    private static let cell = Metrics.rowMenu   // an icon's square

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Metrics.gap) {
                dot(nil)
                ForEach(ProjectColor.allCases, id: \.self) { dot($0) }
            }
            .padding(Metrics.popoverInset)
            Divider()
            VStack(alignment: .leading, spacing: Metrics.gapTight) {
                ForEach(Profile.icons, id: \.title) { group in
                    Text(group.title).font(.ui(TextSize.caption, weight: .semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 0) { ForEach(group.names, id: \.self, content: icon) }
                }
            }
            .padding(Metrics.popoverInset)
            Divider()
            Button("Initials") { Self.apply(.icon(nil), to: &profile) }
                .buttonStyle(PointerButtonStyle())
                .frame(maxWidth: .infinity)
                .padding(.vertical, Metrics.gap)
        }
        .fixedSize()
    }

    /// A colour's dot, or Automatic's empty ring with a stroke through it. The chosen one has a ring around it.
    private func dot(_ color: ProjectColor?) -> some View {
        let chosen = Self.isChosen(.color(color), in: profile)
        return Button {
            Self.apply(.color(color), to: &profile)
        } label: {
            ZStack {
                if let color {
                    Circle().fill(Color(nsColor: color.color))
                } else {
                    Circle().strokeBorder(.tertiary, lineWidth: Metrics.hairline)
                    Rectangle().fill(.tertiary).frame(width: Metrics.hairline).rotationEffect(.degrees(45))
                }
            }
            .frame(width: Self.side, height: Self.side)
            .clipShape(Circle())
            .padding(Metrics.gapTight)
            .overlay(
                Circle().strokeBorder(
                    chosen ? Color(nsColor: profile.hue.color) : .clear, lineWidth: Metrics.strokeBold))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(color?.title ?? String(localized: "Automatic")))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func icon(_ name: String) -> some View {
        IconCell(name: name, chosen: Self.isChosen(.icon(name), in: profile), tint: Color(nsColor: profile.hue.color)) {
            Self.apply(.icon(name), to: &profile)
        }
    }
}

/// An icon in the picker, the chosen one in the profile's colour on the chosen grey; under the pointer the hover grey
/// fades in, and held, it dips (`pressDip`).
private struct IconCell: View {
    let name: String, chosen: Bool, tint: Color, pick: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: pick) {
            Image(nsImage: Profile.icon(name) ?? NSImage()).renderingMode(.template)
                .foregroundStyle(chosen ? tint : .primary)
                .frame(width: Metrics.rowMenu, height: Metrics.rowMenu)
                .background(Circle().fill(Color(nsColor: chosen ? .fillSelected : hovering ? .fillHover : .clear)))
                .contentShape(Circle())
        }
        .buttonStyle(Dipping())
        .onHover { hovering = $0 }
        .animation(Motion.reduced ? nil : .easeOut(duration: Motion.fast), value: hovering)
        .accessibilityLabel(Text(name.replacingOccurrences(of: "-", with: " ")))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private struct Dipping: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.pressDip(configuration.isPressed)
        }
    }
}
