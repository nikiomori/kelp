import Core
import Foundation

/// How the user arranged the sidebar, kept in the daemon's UI state (`state.set`): the order rows were dragged into,
/// the rows muted or parked, and the projects' colours. It belongs to the sidebar, and sits next to AppModel's mirror
/// of the daemon.
@MainActor
@Observable
@_spi(Window) public final class Arrangement {
    @ObservationIgnored unowned let app: AppModel
    init(app: AppModel) { self.app = app }

    /// Project and workspace ids in the order they were dragged into in the sidebar. Ids never moved come after them.
    package var order: [String] = [] {
        didSet {
            rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
            app.uiState[StateKeys.sidebarOrder] = try? .from(order)
        }
    }
    /// Each id's place in `order`. It is made once each time `order` changes, not each time a list is sorted.
    private(set) var rank: [String: Int] = [:]
    /// Removes projects and workspaces that were removed from the order, which otherwise kept every id ever dragged.
    /// It runs only on a removal the daemon reported, never from a list (a list not read yet would say everything is
    /// gone).
    func forget(_ ids: [String]) {
        let gone = Set(ids)
        if order.contains(where: gone.contains) { order.removeAll(where: gone.contains) }
    }
    /// Muted rows: id → until when (`Mutes`).
    package var mutes: [String: Date] = [:] { didSet { app.uiState[StateKeys.muted] = Mutes.value(mutes) } }
    /// Agents parked: id → until when (`Parking`).
    package var parked: [String: Date] = [:] {
        didSet {
            app.uiState[Parking.key] = Mutes.value(parked)
            endParksOnTime()
        }
    }
    /// Why a parked agent came back. It shows on the agent's row until the agent is opened.
    package var parkedBack: [String: String] = [:]
    /// The runs failed at each folder's last CI reading (`followParked`), so only a run that newly failed brings an
    /// agent back. Kept past the reading being forgotten: the same old failure read again is no news.
    @ObservationIgnored var ciFailed: [String: Set<Int>] = [:]
    /// Each project's colour, by id.
    package var projectColors: [String: ProjectColor] = [:] {
        didSet { app.uiState[ProjectColor.key] = ProjectColor.value(projectColors) }
    }
    /// The Kelp profile whose projects the sidebar lists while there are two or more (`AppModel.shownProfile`).
    var profile = Profile.defaultId {
        didSet { app.uiState[Self.profileKey] = profile == Profile.defaultId ? nil : .string(profile) }
    }
    static let profileKey = "sidebar.profile"
    /// The Kelp profile of each project moved to one, as project id → profile id (`repo.profiles`). The rest belong to
    /// the default profile (`profileId(ofProject:)`).
    package var projectProfiles: [String: String] = [:]
    /// The colour a project would get from the dot under the pointer in its menu. It is shown but not kept.
    package var colorPreview: (project: String, color: ProjectColor?)?
}
