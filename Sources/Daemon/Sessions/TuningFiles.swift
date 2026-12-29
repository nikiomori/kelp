import Agents
import Core
import Foundation

/// The two files between Kelp and its plugin in OpenCode 2 or Kilo (`PluginTuning`): what a chat can run with, and what
/// was picked for it. They are beside the session's log and go with it. An agent that was started without them, or on
/// another computer, has none.
struct TuningFiles {
    /// The endings of a session's own files in the history folder.
    static let endings = ["log", "trail", "offers", "choice"]

    /// What there is to pick, as the plugin said it and as the menus list it.
    typealias Offers = (said: PluginTuning.Offers, listed: SessionOffers.Offers)

    let agent: PluginTuning
    private let offered: URL, picked: URL, memo: StatMemo<Offers?>

    init?(_ session: Session, in history: URL, _ memo: StatMemo<Offers?> = .init()) {
        guard session.tmux == nil, let agent = PluginTuning(agent: session.agent) else { return nil }
        self.agent = agent
        self.memo = memo
        offered = history.appendingPathComponent("\(session.id).offers")
        picked = history.appendingPathComponent("\(session.id).choice")
    }

    var offers: Offers? {
        memo.value(offered.path) {
            let said: PluginTuning.Offers? = Self.read(offered)
            return said.map { ($0, $0.listed) }
        }
    }

    /// What was picked and the agent hasn't taken yet.
    var pick: PluginTuning.Pick? { Self.read(picked) }

    /// Written in place, as the plugin watches this very file.
    func put(_ pick: PluginTuning.Pick?) throws {
        try (pick.map { try JSONEncoder().encode($0) } ?? Data()).write(to: picked)
    }

    /// When one of the two last changed.
    var changed: Date { [offered, picked].compactMap { FileManager.default.modified($0.path) }.max() ?? .distantPast }

    private static func read<T: Decodable>(_ file: URL) -> T? {
        guard let data = Data(contentsIfAny: file), !data.isEmpty else { return nil }
        return Log.session.attempt("reading \(file.lastPathComponent)") {
            try JSONDecoder().decode(T.self, from: data)
        }
    }
}

extension Conversations {
    func tuning(of session: Session) -> TuningFiles? { TuningFiles(session, in: history, tunings) }
}

/// What such an agent was last seen to run with.
struct SeenRunning {
    var runs: PluginTuning.Runs?, at = Date.distantPast
    /// When its screen was last looked at, and how much was printed by then.
    var looked = Date.distantPast, size = 0
    /// What was picked last, which its screen may not say.
    var picked: ChatChoice?
}
