import Core
import Foundation

/// The agents that Kelp's plugin in them changes to another model, effort or mode while they run (`Hooks.tuning`):
/// OpenCode 2 at once, Kilo with its next message. What there is to pick and what was picked are in two files beside
/// the session's log.
/// Limit: a mode of the user's own making is named, but can't be picked. A chat put into Plan keeps its model, also
/// when the user's settings give Plan one of its own.
public enum PluginTuning: String, CaseIterable, Sendable {
    case opencode, kilo

    public init?(agent: String?) {
        guard let agent, let known = Self(rawValue: agent) else { return nil }
        self = known
    }

    /// Names the two files to the plugin, without their endings.
    public static let variable = "KELP_TUNING"

    /// The agent's own agent that does the work, and asks before it does what needs it.
    var works: String { self == .kilo ? "code" : "build" }

    /// The mode as its terminal calls it.
    public func name(_ mode: ChatSetup.Mode) -> String? {
        switch mode {
        case .manual: works.capitalized
        case .plan: "Plan"
        default: nil
        }
    }

    /// What the plugin says there is to pick.
    public struct Offers: Codable, Sendable {
        public struct Model: Codable, Sendable {
            /// "provider/model", its name, and its provider's.
            var id: String, name: String, provider: String?, efforts: [String]
        }
        var models: [Model], modes: [ChatSetup.Mode]

        /// The menus' rows, by provider and name. Two models of one name say whose they are, and one that has efforts
        /// also runs with none of them.
        public var listed: SessionOffers.Offers {
            let same = Dictionary(grouping: models, by: \.name)
            let rows = models.sorted { ($0.provider ?? "", $0.name) < ($1.provider ?? "", $1.name) }.map { model in
                let whose = same[model.name]?.count == 1 ? nil : model.provider
                return SessionOffers.Model(
                    id: model.id, name: whose.map { "\(model.name) (\($0))" } ?? model.name,
                    efforts: model.efforts.isEmpty ? [] : [none] + model.efforts)
            }
            return .init(models: rows, modes: modes)
        }
    }

    /// What the chat runs with, as the line under its prompt says: the model by its id, and the mode by its name there.
    public struct Runs: Codable, Sendable, Equatable {
        var model: String
        var effort: String?
        var mode: ChatSetup.Mode?
        var agent: String

        /// Whether that is what was picked.
        public func has(_ choice: ChatChoice) -> Bool {
            choice.model.map { $0 == model } ?? true && choice.mode.map { $0 == mode } ?? true
                && choice.effort.map { $0 == effort ?? none } ?? true
        }
    }

    /// The effort of a model that is left to choose it itself.
    public static let none = "default"

    /// What was picked, for the plugin: in which conversation, if anything was said in it yet, and over what.
    public struct Pick: Codable, Sendable {
        var session: String?, choice: ChatChoice, over: Runs?
        public init(_ choice: ChatChoice, in session: String?, over: Runs?) {
            self.session = session
            self.choice = choice
            self.over = over
        }

        /// For a copy of the chat's conversation, which may end before the message that said what it runs with `now`:
        /// that, with what is still to come of `pick`.
        public init?(again pick: Pick?, _ now: Runs?) {
            let due = pick?.due(now), effort = due?.model == nil ? now.map { $0.effort ?? none } : nil
            if due == nil, now == nil { return nil }
            self.init(
                ChatChoice(
                    model: due?.model ?? now?.model, effort: due?.effort ?? effort, mode: due?.mode ?? now?.mode),
                in: nil, over: nil)
        }

        /// What is still to come of it, when the chat runs with `now`. What was changed in the terminal since goes
        /// first, as in the plugin.
        public func due(_ now: Runs?) -> ChatChoice? {
            guard let now else { return choice }
            if now.has(choice) { return nil }
            guard let over else { return choice }
            var due = choice
            if (now.model, now.effort) != (over.model, over.effort) { (due.model, due.effort) = (nil, nil) }
            if now.mode != over.mode { due.mode = nil }
            return due.model == nil && due.effort == nil && due.mode == nil ? nil : due
        }
    }

    /// "┃  Build · Beta Stand-in · high", the last line in the prompt's frame: the agent, the model with its provider,
    /// and its effort. After the agent comes "auto" when it needn't ask, and what Kilo's vim keys are in; after the
    /// effort, how much of a plan is used.
    private static let line = HeldRegex(
        /┃ +(\S+(?: \S+)*?)(?: auto)?(?: {2}[^·\n]*)? ?· ([^·\n]+?)(?: · ([\w-]+))?(?: {2,}[^\n]*)?\n *╹▀/)

    /// What the chat runs with, as its `screen` says, as text without escapes. nil when that can't be told: a menu is
    /// over the line, or the pane is too narrow for the names.
    public func runs(on screen: String, _ offers: Offers) -> Runs? {
        guard let line = screen.matches(of: Self.line.regex).last else { return nil }
        // Where there is little room, the provider goes first.
        let named = offers.models.filter { line.2 == $0.name }
        guard
            let model = offers.models.first(where: { line.2 == "\($0.name) \($0.provider ?? "")" })
                ?? (named.count == 1 ? named[0] : nil)
        else { return nil }
        let mode = [ChatSetup.Mode.manual, .plan].first { name($0) == String(line.1) }
        return Runs(model: model.id, effort: line.3.map(String.init), mode: mode, agent: String(line.1))
    }

    /// `read`, what the chat's record says it ran with last, with what it runs with `now` and what it `took` since. An
    /// `asleep` one takes `pick` as it wakes.
    public func setup(
        _ read: ChatSetup?, now: Runs? = nil, took: ChatChoice? = nil, pick: Pick?, _ offers: SessionOffers.Offers,
        asleep: Bool = false
    ) -> ChatSetup {
        // The record leaves the provider out.
        func name(_ id: String) -> String {
            offers.models.first { $0.id == id || $0.id.hasSuffix("/" + id) }?.name ?? id
        }
        var setup = read ?? ChatSetup(), next = asleep || self == .kilo ? pick?.due(now) : nil
        setup.takes = true
        if let now {
            (setup.model, setup.effort, setup.mode) = (now.model, now.effort, now.mode)
            setup.modeName = now.mode == nil ? now.agent : nil
            // Kilo's terminal draws the model that a message took first, and its effort a moment later.
            if now.effort == nil, now.model == pick?.choice.model { setup.effort = pick?.choice.effort }
        }
        setup.follow(took)
        setup.model = setup.model.map(name)
        if setup.effort == Self.none { setup.effort = nil }
        if let model = next?.model { next?.model = name(model) }
        setup.next = next
        return setup
    }
}
