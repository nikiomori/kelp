import Core
import Foundation

/// How Kelp's plugins in OpenCode 2 and Kilo Code say what a chat can run with, for the menus under its field, and take
/// what is picked there (`PluginTuning`). Both go through files that the environment names. In a program started
/// without that name, OpenCode 1 among them, they do nothing.
extension Hooks {
    static func tuning(_ agent: PluginTuning) -> String {
        """
        // What the chat can run with goes to Kelp in one file, and what is picked there comes in another.
        const tuning = process.env.\(PluginTuning.variable), modes = { \(agent.works): "manual", plan: "plan" };
        const offer = (models, agents) => {
          const has = Object.keys(modes).filter((one) => agents.includes(one)).map((one) => modes[one]);
          if (models.length) writeFileSync(tuning + ".offers", JSON.stringify({ models, modes: has }));
        };
        const picked = () => { try { return readFileSync(tuning + ".choice", "utf8"); } catch { return ""; } };
        const taken = (text) => { if (picked() === text) writeFileSync(tuning + ".choice", ""); };
        const agentOf = (mode) => Object.keys(modes).find((one) => modes[one] === mode);
        const parted = (model) => [model.slice(0, model.indexOf("/")), model.slice(model.indexOf("/") + 1)];
        const level = (effort) => effort === "default" ? undefined : effort;
        """
    }

    /// OpenCode 2's terminal changes its session at once, and that counts from the next request on, in the middle of a
    /// turn too. What was picked in the terminal and not sent yet stands in front of the session's own there, for as
    /// long as the two differ, so it is made the session's own first. A chat with nothing said has no session yet: it
    /// gets one.
    static let tuningTUI = """
        const tunes = ({ client, data, location, ui }) => {
          if (!tuning) return () => {};
          let agents = [], busy = false;
          const wait = (ms) => new Promise((next) => setTimeout(next, ms));
          const until = async (done) => { for (let looks = 0; looks < 50 && !done(); looks++) await wait(20); };
          const list = async (calls) => { const got = await calls.list(); return got.data ?? got; };
          const offers = async () => {
            const [models, providers, all] = await Promise.all([client.model, client.provider, client.agent].map(list));
            agents = all.filter((one) => !one.hidden);
            offer(models.filter((one) => one.enabled !== false && one.status !== "deprecated").map((one) => ({
              id: `${one.providerID}/${one.id}`, name: one.name ?? one.id,
              efforts: (one.variants ?? []).map(({ id }) => id),
              provider: providers.find(({ id }) => id === one.providerID)?.name,
            })), agents.map(({ id }) => id));
          };
          const shown = () => {
            const { providerID, modelID: id, variant } = ui.model.current();
            return { providerID, id, variant };
          };
          const same = (a, b) => ["providerID", "id"].every((key) => a?.[key] === b[key]) &&
            (level(a.variant) === level(b.variant));
          const take = async (text) => {
            const { session, choice: { model, effort, mode }, over } = JSON.parse(text);
            const { type, sessionID } = ui.router.current();
            if (session ? session !== sessionID : !sessionID && type !== "home") return false;   // it shows another
            const now = agents.find(({ id, name }) => (name ?? id).toLowerCase() === over?.agent.toLowerCase())?.id;
            const agent = agentOf(mode) ?? now, [providerID, id] = model ? parted(model) : [];
            const to = (model || effort) && { ...(model ? { providerID, id } : shown()), variant: level(effort) };
            if (!sessionID) {
              const made = await client.session.create({ location, agent, model: to || shown() });
              ui.router.navigate({ type: "session", sessionID: (made.data ?? made).id });
              return true;
            }
            const own = () => data.session.get(sessionID);
            for (const agentID of [now, agent]) {
              if (!agentID || own().agent === agentID) continue;
              await client.session.switchAgent({ sessionID, agent: agentID });
              await until(() => own().agent === agentID);
            }
            const put = async (model) => {
              await client.session.switchModel({ sessionID, model });
              await until(() => same(own().model, model));
            };
            if (to) await put(to);
            if (to && !same(shown(), to)) {
              const before = shown();
              await put(before);
              ui.model.variant.set(before.variant);
              await put(to);
            }
            return true;
          };
          // One that wakes to a pick takes seconds to know its session. Kelp takes back what one at work couldn't do.
          const look = async () => {
            if (busy) return;
            busy = true;
            for (let tries = 0, text; tries < 150 && (text = picked()); tries++) {
              if (await take(text).catch(() => false)) taken(text); else await wait(200);
            }
            busy = false;
          };
          const quietly = (work) => () => work().catch(() => {});
          try {
            writeFileSync(tuning + ".choice", "", { flag: "a" });   // there has to be one to watch
            watch(tuning + ".choice", { persistent: false }, quietly(look));
            quietly(look)();
          } catch {}
          return quietly(offers);
        };
        """

    /// Kilo's terminal says with each message what it is to run with, so what is picked goes into the next one, and the
    /// terminal takes it over from there. What was changed in the terminal after the pick goes first.
    static let tuningMessages = """
        const tunes = (client) => {
          if (!tuning) return {};
          const offers = async () => {
            const { providers } = (await client.config.providers()).data, agents = (await client.app.agents()).data;
            offer(providers.flatMap(({ id, name: provider, models }) => Object.entries(models)
              .filter(([, one]) => one.status !== "deprecated").map(([model, { name, variants }]) => (
                { id: `${id}/${model}`, name: name ?? model, provider, efforts: Object.keys(variants ?? {}) }))),
              agents.filter((one) => !one.hidden).map(({ name }) => name));
          };
          offers().catch(() => {});
          const pass = async ({ sessionID, agent, model: now, variant }, message) => {
            const text = picked();
            if (!text) return;
            const { session, choice: { model, effort, mode }, over } = JSON.parse(text);
            // Not into a subagent's, which has a parent. The chat's own is another one after /new.
            if (session !== sessionID && (await client.session.get({ path: { id: sessionID } })).data?.parentID) return;
            const [providerID, modelID] = model ? parted(model) : [now.providerID, now.modelID];
            // In the terminal the picked model with no effort may be the pick, half drawn: Kelp shows its effort.
            const id = `${now.providerID}/${now.modelID}`, had = level(variant);
            const still = !over || id === over.model && had === level(over.effort) || id === model && !had;
            if ((model || effort) && still) message.model = { providerID, modelID, variant: level(effort) };
            if (mode && (!over || over.mode === modes[agent])) message.agent = agentOf(mode);
            setTimeout(() => taken(text), 500);   // when the terminal shows it, so Kelp never shows the old one again
          };
          return { "chat.message": (input, { message }) => pass(input, message).catch(() => {}) };
        };
        """
}
