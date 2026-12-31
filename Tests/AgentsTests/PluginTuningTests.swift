import Core
import Foundation
import JavaScriptCore
import Testing

@testable import Agents

// The model, effort and mode of OpenCode's and Kilo's chats: what the menus list, what the screen says, and how
// Kelp's plugins in them take what is picked.

private typealias Runs = PluginTuning.Runs

private func offers() throws -> PluginTuning.Offers {
    try JSONDecoder().decode(
        PluginTuning.Offers.self,
        from: Data(
            """
            {"models": [
              {"id": "standin/gamma", "name": "Gamma", "provider": "Stand-in", "efforts": []},
              {"id": "standin/alpha", "name": "Alpha", "provider": "Stand-in", "efforts": ["low", "high"]},
              {"id": "router/lab/alpha", "name": "Alpha", "provider": "A Router", "efforts": []}
            ], "modes": ["manual", "plan"]}
            """.utf8))
}

@Test func twoModelsOfOneNameSayWhoseTheyAre() throws {
    let listed = try offers().listed
    #expect(listed.models.map(\.name) == ["Alpha (A Router)", "Alpha (Stand-in)", "Gamma"])
    #expect(listed.models.map(\.efforts) == [[], ["default", "low", "high"], []])
    #expect(listed.modes == [.manual, .plan])
}

/// The last line in the prompt's frame, as both draw it. A model the plugin didn't list, a name that two have, and
/// other words in its place say nothing.
@Test(
    arguments: [
        (.opencode, "Build · Alpha Stand-in", Runs(model: "standin/alpha", mode: .manual, agent: "Build")),
        (
            .opencode, "Plan · Alpha Stand-in · high",
            Runs(model: "standin/alpha", effort: "high", mode: .plan, agent: "Plan")
        ),
        (.opencode, "My Reviewer · Alpha A Router", Runs(model: "router/lab/alpha", agent: "My Reviewer")),
        (
            .opencode, "Build auto · Gamma Stand-in   5h 42%",
            Runs(model: "standin/gamma", mode: .manual, agent: "Build")
        ),
        (.opencode, "Build · Gamma", Runs(model: "standin/gamma", mode: .manual, agent: "Build")),
        (
            .kilo, "Code  · Alpha Stand-in · low",
            Runs(model: "standin/alpha", effort: "low", mode: .manual, agent: "Code")
        ),
        (.kilo, "Plan  NORMAL  · Gamma Stand-in", Runs(model: "standin/gamma", mode: .plan, agent: "Plan")),
        (.opencode, "Build · Alpha", nil), (.opencode, "Build · Big Pickle OpenCode", nil), (.opencode, "Shell", nil)
    ] as [(PluginTuning, String, Runs?)])
func theLineUnderThePromptSaysWhatRuns(agent: PluginTuning, line: String, runs: PluginTuning.Runs?) throws {
    let screen =
        "  ┃  Build · Delta Nobody\n\n  ┃  a message\n  ┃\n  ┃  \(line)\n  ╹▀▀▀▀▀▀▀▀\n   esc interrupt  20 (0%)"
    #expect(agent.runs(on: screen, try offers()) == runs)
}

/// What is picked for Kilo waits for the next message. What the terminal was changed to since stands instead. OpenCode
/// takes it at once. Either takes it as it wakes.
@Test(
    arguments: [
        (.kilo, nil, "Alpha (Stand-in), high, plan"),
        (.kilo, Runs(model: "standin/gamma", mode: .manual, agent: "Code"), "Alpha (Stand-in), high, plan"),
        (.kilo, Runs(model: "router/lab/alpha", mode: .manual, agent: "Code"), "plan"),
        (.kilo, Runs(model: "standin/gamma", agent: "Review"), "Alpha (Stand-in), high"),
        (.kilo, Runs(model: "router/lab/alpha", agent: "Review"), ""),
        (.opencode, nil, "")
    ] as [(PluginTuning, Runs?, String)])
func whatTheTerminalWasChangedToGoesFirst(agent: PluginTuning, now: PluginTuning.Runs?, waits: String) throws {
    let pick = PluginTuning.Pick(
        ChatChoice(model: "standin/alpha", effort: "high", mode: .plan), in: nil,
        over: Runs(model: "standin/gamma", mode: .manual, agent: "Code"))
    let listed = try offers().listed, next = agent.setup(nil, now: now, pick: pick, listed).next
    #expect([next?.model, next?.effort, next?.mode?.rawValue].compactMap(\.self).joined(separator: ", ") == waits)
    #expect(agent.setup(nil, pick: pick, listed, asleep: true).next?.model == "Alpha (Stand-in)")
}

/// A copy of the chat's conversation goes on with what the chat ran with, and with what was picked for its next message.
/// Another model comes with its own effort. A copy that has all that waits for nothing.
@Test(
    arguments: [
        (nil, Runs(model: "standin/alpha", effort: "high", mode: .plan, agent: "Plan"), "standin/alpha, high, plan"),
        (nil, Runs(model: "standin/gamma", agent: "Review"), "standin/gamma, default"),
        (
            ChatChoice(model: "standin/gamma", effort: nil),
            Runs(model: "standin/alpha", effort: "high", mode: .plan, agent: "Plan"), "standin/gamma, plan"
        ),
        (
            ChatChoice(model: nil, effort: "low", mode: .manual),
            Runs(model: "standin/alpha", effort: "high", mode: .plan, agent: "Plan"), "standin/alpha, low, manual"
        ),
        (ChatChoice(model: nil, effort: nil, mode: .plan), nil, "plan"), (nil, nil, nil)
    ] as [(ChatChoice?, Runs?, String?)])
func aCopyGoesOnWithWhatTheChatRanWith(picked: ChatChoice?, now: PluginTuning.Runs?, runs: String?) throws {
    let again = PluginTuning.Pick(again: picked.map { .init($0, in: "a", over: now) }, now)
    let said = again.map { [$0.choice.model, $0.choice.effort, $0.choice.mode?.rawValue].compactMap(\.self) }
    #expect(said?.joined(separator: ", ") == runs)
    #expect(again?.session == nil && again?.over == nil)
    let next = PluginTuning.kilo.setup(nil, now: now, pick: again, try offers().listed).next
    #expect((next == nil) == (picked == nil))
}

/// The screen comes before the chat's record, which has no provider and may be a message behind. What was taken since
/// the screen could be read goes over both.
@Test func theScreenComesBeforeTheRecord() throws {
    let read = ChatSetup(model: "gamma", effort: "low", mode: .plan), listed = try offers().listed
    let recorded = PluginTuning.opencode.setup(read, pick: nil, listed)
    #expect(recorded.model == "Gamma" && recorded.effort == "low" && recorded.mode == .plan && recorded.takes == true)
    var runs = Runs(model: "standin/alpha", mode: .manual, agent: "Build")
    var shown = PluginTuning.opencode.setup(read, now: runs, pick: nil, listed)
    #expect(shown.model == "Alpha (Stand-in)" && shown.effort == nil && shown.mode == .manual)
    (runs.mode, runs.agent) = (nil, "Review")
    shown = PluginTuning.opencode.setup(read, now: runs, pick: nil, listed)
    #expect(shown.mode == nil && shown.modeName == "Review")
    let took = ChatChoice(model: nil, effort: "high")
    shown = PluginTuning.opencode.setup(read, now: runs, took: took, pick: nil, listed)
    #expect(shown.model == "Alpha (Stand-in)" && shown.effort == "high" && shown.modeName == "Review")
    #expect(PluginTuning.kilo.setup(ChatSetup(effort: "default"), pick: nil, listed).effort == nil)
    // Kilo's terminal has drawn the model that a message took, and not the effort yet.
    let pick = PluginTuning.Pick(
        ChatChoice(model: "standin/alpha", effort: "high"), in: "a", over: Runs(model: "standin/gamma", agent: "Code"))
    runs = Runs(model: "standin/alpha", agent: "Code")
    shown = PluginTuning.kilo.setup(read, now: runs, pick: pick, listed)
    #expect(shown.model == "Alpha (Stand-in)" && shown.effort == "high" && shown.next == nil)
}

// MARK: The plugins

/// What both plugins get from their program's lists. `files` are the two they share with Kelp.
private let program = """
    var files = {}, watched, lists = {
      models: [
        { providerID: "standin", id: "alpha", name: "Alpha", variants: [{ id: "low" }, { id: "high" }], enabled: true },
        { providerID: "standin", id: "beta", name: "Beta", variants: [{ id: "high" }], enabled: true },
        { providerID: "standin", id: "gamma", enabled: true },
        { providerID: "standin", id: "off", name: "Off", enabled: false },
        { providerID: "standin", id: "old", name: "Old", status: "deprecated" },
      ],
      providers: [{ id: "standin", name: "Stand-in" }],
    };
    function readFileSync(file) { return files[file] ?? ""; }
    function writeFileSync(file, text, { flag } = {}) { files[file] = (flag ? files[file] ?? "" : "") + text; }
    function watch(file, options, then) { watched = then; }
    process.env.KELP_TUNING = "/k/s";
    """

/// OpenCode 2's terminal, with its own rules for what was picked in it and not sent yet: that stands in front of the
/// session's own until the session has the same.
private let terminal = """
    var session, draft = { models: {} }, route = { type: "session", sessionID: "a" };
    const usual = { providerID: "standin", id: "alpha" };
    const eq = (a, b) => a && b && a.id === b.id && (a.variant ?? "default") === (b.variant ?? "default");
    const agentNow = () => draft.agent ?? session?.agent ?? "build";
    const modelNow = () =>
      draft.models[agentNow()] ?? (session?.agent === agentNow() ? session.model : undefined) ?? usual;
    const foot = () => [agentNow(), modelNow().id, modelNow().variant ?? "default"].join(" ");
    const done = (made) => Promise.resolve({ data: made });
    const api = {
      location: { directory: "/p" },
      client: {
        model: { list: () => done(lists.models) }, provider: { list: () => done(lists.providers) },
        agent: { list: () => done([{ id: "build", name: "Build" }, { id: "plan", name: "Plan" },
          { id: "my reviewer", name: "My reviewer" }, { id: "title", name: "Title", hidden: true }]) },
        session: {
          create: ({ location, agent, model }) => {
            session = { agent: agent ?? "build", model };
            log.push("made in " + location.directory);
            return done({ id: "new" });
          },
          switchAgent: ({ sessionID, agent }) => {
            log.push(sessionID + " " + agent);
            session.agent = agent;
            if (draft.agent === agent) delete draft.agent;
            return done();
          },
          switchModel: ({ sessionID, model }) => {
            log.push([sessionID, model.id, model.variant ?? "default"].join(" "));
            session.model = model;
            return done();
          },
        },
      },
      data: { listen: (then) => { heard = then; }, session: { get: () => session, root: (id) => id } },
      ui: {
        router: { current: () => route, navigate: (to) => { route = to; } },
        model: { current: () => ({ providerID: "standin", modelID: modelNow().id, variant: modelNow().variant }),
          variant: { set: (variant) => {
            const picked = { ...modelNow(), variant };
            if (eq(picked, session?.model)) delete draft.models[agentNow()]; else draft.models[agentNow()] = picked;
          } } },
      },
    };
    var heard;
    """

private func plugin(_ script: String, _ around: String...) throws -> JSContext {
    try hookedJS(script, in: program + around.joined())
}

/// Runs what waits for a moment, and what that starts.
private func pass(_ js: JSContext) {
    for _ in 0..<300 { js.evaluateScript("waits.shift()?.()") }
}

/// The plugin says what there is once OpenCode has its lists, in the names of its terminal. A model without one has its
/// id.
@Test(arguments: [true, false]) func thePluginSaysWhatThereIs(openCode2: Bool) throws {
    let js = try plugin(openCode2 ? Hooks.tuiPluginJS : Hooks.pluginJS, terminal)
    if openCode2 {
        js.evaluateScript("exported.setup(api)")
        #expect(js.evaluateScript(#"files["/k/s.offers"]"#).isUndefined)
        js.evaluateScript(#"heard({ details: { type: "agent.updated" } })"#)
    } else {
        js.evaluateScript(
            """
            const models = Object.fromEntries(lists.models.filter((one) => one.id !== "off").map((one) => [one.id, {
              ...one, variants: one.variants && Object.fromEntries(one.variants.map(({ id }) => [id, {}])) }]));
            exported({ client: {
              config: { providers: () => done({ providers: [{ ...lists.providers[0], models }] }) },
              app: { agents: () => done([{ name: "code" }, { name: "plan" }, { name: "title", hidden: true }]) },
            } });
            """)
    }
    #expect(js.exception == nil)
    let said = try #require(js.evaluateScript(#"files["/k/s.offers"]"#).toString())
    let listed = try JSONDecoder().decode(PluginTuning.Offers.self, from: Data(said.utf8)).listed
    #expect(listed.models.map(\.id) == ["standin/alpha", "standin/beta", "standin/gamma"])
    #expect(listed.models.map(\.name) == ["Alpha", "Beta", "gamma"] && listed.modes == [.manual, .plan])
    #expect(listed.models.first?.efforts == ["default", "low", "high"])
}

/// What is picked in Kelp is what OpenCode runs with then, also when its terminal has something picked and not sent. The
/// one Kelp can't see, a mode gone back to with ⇥, takes a second time, once the screen shows that it's in the way.
@Test(arguments: [
    ("", ChatChoice(model: "standin/beta", effort: "high"), "Build", "build beta high"),
    ("", ChatChoice(model: nil, effort: "low"), "Build", "build alpha low"),
    ("", ChatChoice(model: nil, effort: nil, mode: .plan), "Build", "plan alpha default"),
    ("draft.models.build = { id: 'beta' }", ChatChoice(model: nil, effort: "high"), "Build", "build beta high"),
    (
        "draft.models.build = { id: 'beta' }", ChatChoice(model: "standin/alpha", effort: "low"), "Build",
        "build alpha low"
    ),
    ("draft.agent = 'plan'", ChatChoice(model: "standin/beta", effort: "default"), "Plan", "plan beta default"),
    ("draft.agent = 'plan'", ChatChoice(model: nil, effort: nil, mode: .manual), "Plan", "build alpha default"),
    (
        "draft.agent = 'my reviewer'", ChatChoice(model: nil, effort: nil, mode: .plan), "My Reviewer",
        "plan alpha default"
    ),
    (
        "[draft.agent, session.agent] = ['build', 'plan']", ChatChoice(model: nil, effort: nil, mode: .plan), "Build",
        "plan alpha default"
    )
])
func whatIsPickedIsWhatOpenCodeRunsWith(before: String, choice: ChatChoice, shown: String, runs: String) throws {
    let js = try plugin(Hooks.tuiPluginJS, terminal)
    js.evaluateScript("session = { agent: 'build', model: usual }; exported.setup(api); \(before)")
    js.evaluateScript(#"heard({ details: { type: "agent.updated" } })"#)
    try pick(choice, in: "a", over: Runs(model: "standin/alpha", agent: shown), js)
    #expect(js.exception == nil)
    #expect(js.evaluateScript("foot()").toString() == runs)
    #expect(js.evaluateScript(#"files["/k/s.choice"]"#).toString() == "")
}

/// A chat with nothing said has no session yet, so it gets one. Only the chat Kelp shows is changed: with another one in
/// the terminal the pick stays where it is, for Kelp to take back.
@Test(
    arguments: [
        ("{ type: 'home' }", nil, "plan beta high", true), ("{ type: 'home' }", "a", "build alpha default", false),
        ("{ type: 'session', sessionID: 'b' }", "a", "build alpha default", false),
        ("{ type: 'help' }", nil, "build alpha default", false)
    ] as [(String, String?, String, Bool)])
func onlyTheChatShownIsChanged(route: String, chat: String?, runs: String, isTaken: Bool) throws {
    let js = try plugin(Hooks.tuiPluginJS, terminal)
    js.evaluateScript("route = \(route); exported.setup(api)")
    try pick(ChatChoice(model: "standin/beta", effort: "high", mode: .plan), in: chat, over: nil, js)
    #expect(js.exception == nil)
    #expect(js.evaluateScript("foot()").toString() == runs)
    #expect(js.evaluateScript(#"files["/k/s.choice"] === """#).toBool() == isTaken)
    #expect(js.evaluateScript("log.join()").toString() == (isTaken ? "made in /p" : ""))
}

private func pick(_ choice: ChatChoice, in chat: String?, over: PluginTuning.Runs?, _ js: JSContext) throws {
    let text = String(
        decoding: try JSONEncoder().encode(PluginTuning.Pick(choice, in: chat, over: over)), as: UTF8.self)
    js.setObject(text, forKeyedSubscript: "text" as NSString)
    js.evaluateScript(#"files["/k/s.choice"] = text; watched?.()"#)
    pass(js)
}

/// Kilo's next message goes with what was picked, unless its terminal was changed since: also the first in another
/// conversation, after /new. A subagent's never does. The pick is gone once the terminal shows it, so that Kelp doesn't
/// show what was before for a moment.
@Test(
    arguments: [
        (ChatChoice(model: "standin/beta", effort: "high", mode: .plan), "a", "alpha - code", "beta high plan"),
        (ChatChoice(model: "standin/beta", effort: "default"), "a", "alpha - code", "beta - code"),
        (ChatChoice(model: nil, effort: "low"), "a", "alpha - code", "alpha low code"),
        (ChatChoice(model: "standin/beta", effort: "high", mode: .plan), "a", "gamma - code", "gamma - plan"),
        (ChatChoice(model: "standin/beta", effort: "high"), "a", "beta - code", "beta high code"),
        (ChatChoice(model: "standin/beta", effort: "high"), "a", "beta low code", "beta low code"),
        (ChatChoice(model: "standin/beta", effort: nil, mode: .plan), "a", "alpha low code", "alpha low plan"),
        (ChatChoice(model: "standin/beta", effort: nil, mode: .plan), "a", "alpha - review", "beta - review"),
        (ChatChoice(model: "standin/beta", effort: nil, mode: .plan), "new", "alpha - code", "beta - plan"),
        (ChatChoice(model: "standin/beta", effort: nil, mode: .plan), "child", "alpha - code", "alpha - code")
    ])
func kilosNextMessageGoesWithWhatWasPicked(choice: ChatChoice, chat: String, runs: String, sent: String) throws {
    let js = try plugin(Hooks.pluginJS)
    js.evaluateScript(
        """
        const get = async ({ path: { id } }) => ({ data: { id, parentID: id === "child" ? "a" : undefined } });
        var hears; exported({ client: { session: { get } } }).then((plugin) => { hears = plugin; });
        """)
    try pick(choice, in: "a", over: Runs(model: "standin/alpha", mode: .manual, agent: "Code"), js)
    js.evaluateScript(
        """
        const [modelID, level, agent] = "\(runs)".split(" "), variant = level === "-" ? undefined : level;
        const model = { providerID: "standin", modelID }, message = { model: { ...model, variant }, agent };
        hears["chat.message"]({ sessionID: "\(chat)", agent, model, variant }, { message });
        """)
    #expect(js.exception == nil)
    let said = js.evaluateScript("[message.model.modelID, message.model.variant ?? '-', message.agent].join(' ')")
    #expect(said?.toString() == sent)
    #expect(js.evaluateScript(#"files["/k/s.choice"] !== """#).toBool())
    pass(js)
    #expect(js.evaluateScript(#"files["/k/s.choice"] === """#).toBool() == (chat != "child"))
}

/// Without Kelp's files, as in OpenCode 1 and in any version that lacks a call, the plugins do the rest of their work.
@Test(arguments: [Hooks.tuiPluginJS, Hooks.pluginJS], ["delete process.env.KELP_TUNING", "delete api.client"])
func aProgramWithoutTheCallsGoesOn(script: String, lacks: String) throws {
    let js = try plugin(script, terminal, lacks)
    js.evaluateScript(
        script == Hooks.pluginJS
            ? """
            exported(api).then(({ event }) => {
              event({ event: { type: "session.status", properties: { sessionID: "a", status: { type: "busy" } } } });
            });
            """
            : """
            exported.setup(api);
            heard({ details: { type: "agent.updated" } });
            heard({ details: { type: "session.execution.started", data: { sessionID: "a" } } });
            """)
    try pick(ChatChoice(model: "standin/beta", effort: nil), in: "a", over: nil, js)
    #expect(js.exception == nil)
    #expect(js.evaluateScript("hooks.map((hook) => hook.args).join()").toString() == "hook working")
    #expect(js.evaluateScript("Object.keys(files).join()").toString() == "/k/s.choice")
}
