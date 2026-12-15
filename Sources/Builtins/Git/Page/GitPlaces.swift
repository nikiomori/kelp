import AppKit
import DesignKit

/// What the Git page shows, one at a time, chosen in the column on its left.
enum GitPlace: Hashable, CaseIterable {
    case history, branches

    var title: String {
        switch self {
        case .history: String(localized: "History")
        case .branches: String(localized: "Branches")
        }
    }
    @MainActor var symbol: String {
        switch self {
        case .history: "clock"
        case .branches: GitPageTab.symbol
        }
    }
}

/// The Git page's column of places. Branches says how many local branches the project has, which Source Control's
/// own reading already knows; nothing is read for the count.
@MainActor
final class GitPlaceList: SourceList<GitPlace> {
    init(chosen: @escaping () -> GitPlace, choose: @escaping (GitPlace) -> Void) {
        super.init(label: String(localized: "Places"), chosen: chosen, choose: choose)
    }

    func show(branches: Int?) {
        show(GitPlace.allCases.map(Row.source), counts: [.branches: branches ?? 0])
    }

    override func view(for source: GitPlace) -> NSView {
        let icon = NSImageView(image: .symbol(source.symbol))
        icon.symbolConfiguration = .chrome()
        icon.contentTintColor = .secondaryLabelColor
        icon.imageScaling = .scaleNone
        icon.widthAnchor.constraint(equalToConstant: Metrics.iconSlot).isActive = true
        return cell(icon, source.title, source)
    }
}
