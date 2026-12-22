// The contract with the Mac, in one file: the sealed envelope, paths, the shape of an Agent, how lastReply is shown.
// The two things the brief marks as unsettled (ask.kind for other agents, lastReply's format) change here only.
import { markdown } from './md.js';

const STATUSES = ['working', 'waiting', 'done', 'error', 'idle', 'hibernated', 'exited'];

/** An Agent as the page uses it: an unknown status is idle, an unknown kind of ask is a question (answered by text).
    A question may list `choices`, the labels of its answers, one of which `choose` takes; a permission may say what
    This Session would allow (`session`). */
export function agentFrom(raw) {
  const choices = Array.isArray(raw.ask?.choices) && raw.ask.choices.every(c => typeof c === 'string') ? raw.ask.choices : null;
  const permission = raw.ask?.kind === 'permission' && typeof raw.ask.id === 'string' && !!raw.ask.id;
  const session = permission && typeof raw.ask.session === 'string' ? raw.ask.session : null;
  const ask = raw.ask && typeof raw.ask.text === 'string'
    ? { kind: permission ? 'permission' : 'question', text: raw.ask.text, id: raw.ask.id, choices, session }
    : null;
  return { ...raw, status: STATUSES.includes(raw.status) ? raw.status : 'idle', ask };
}

/** `GET agents/<id>` may carry `turns`, the conversation's last ones in order: {role: "user", text, at?} what you
    asked, {role: "did", text} what the agent did, in a line, {role: "agent", text} what it said. The page then shows
    those; without them, `lastReply` alone; with neither, `unreadable: true` says Kelp can't read this agent's. */

/** lastReply as DOM nodes. Plain text reads fine through the Markdown parser; swap it here if a format flag arrives. */
export const replyNodes = text => markdown(text ?? '');

/** Set by the page: what to do when the Mac says this device is not paired. */
export const on = { unpaired() {} };

// ---- the envelope
// Everything to the Mac goes as POST /api/call {mac, device, box}. AES-256-GCM seals the pairing call with the
// invitation key and later calls with the phone's own key. The relay sees the Mac and device IDs.
// What is sealed says which way it goes ("q" a request, "r<n>" its answer, "e<n>.<i>" the i-th
// event of a stream), and n never repeats, so nothing can be replayed, swapped or reordered.
// The page itself still comes from the relay: this guards what passes, not against a relay that serves another page.

const text = new TextEncoder(), plain = new TextDecoder();
function encode(bytes) {
  let out = '';
  for (let i = 0; i < bytes.length; i += 8192) out += String.fromCharCode(...bytes.subarray(i, i + 8192));
  return btoa(out).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}
const decode = value => Uint8Array.from(atob(value.replace(/-/g, '+').replace(/_/g, '/')), c => c.charCodeAt(0));

async function seal(key, about, value) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const sealed = await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: text.encode(about) }, key, text.encode(JSON.stringify(value)));
  const box = new Uint8Array(12 + sealed.byteLength);
  box.set(iv);
  box.set(new Uint8Array(sealed), 12);
  return encode(box);
}
async function unseal(key, about, box) {
  const bytes = decode(box);
  return JSON.parse(plain.decode(await crypto.subtle.decrypt({ name: 'AES-GCM', iv: bytes.subarray(0, 12), additionalData: text.encode(about) }, key, bytes.subarray(12))));
}

// The pairing: {mac, device, key}. The key is kept as one the page can use and cannot read back.
function store(mode, work) {
  return new Promise((done, failed) => {
    const opening = indexedDB.open('kelp', 1);
    opening.onupgradeneeded = () => opening.result.createObjectStore('kept');
    opening.onerror = () => failed(opening.error);
    opening.onsuccess = () => {
      const db = opening.result, tx = db.transaction('kept', mode);
      let asked;
      tx.oncomplete = () => { db.close(); done(asked?.result); };
      tx.onabort = () => { db.close(); failed(tx.error); };
      try { asked = work(tx.objectStore('kept')); }
      catch (error) { tx.abort(); failed(error); }
    };
  });
}
const kept = name => store('readonly', entries => entries.get(name));
let me = await kept('pairing').catch(() => null);
let candidate = await kept('candidate').catch(() => null);
const pairingLock = work => navigator.locks?.request('kelp-pairing', work) ?? work();

let last = 0;
/** A number no earlier request of this phone had: the time, and 12 bits against two in one millisecond. */
// Limit: past 2^53 in September 2039, when the Mac's Number.isSafeInteger refuses every call; then count from a
// later epoch, with each device's newest number moved over by the Mac.
const stamp = () => last = Math.max(last + 1, Date.now() * 4096 + crypto.getRandomValues(new Uint16Array(1))[0] % 4096);

function send(phone, n, method, path, body, signal) {
  return seal(phone.key, 'q', { n, method, path, body }).then(box => fetch('/api/call', {
    method: 'POST', signal,
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ mac: phone.mac, device: phone.device, box }),
  }));
}

async function request(phone, method, path, body, signal) {
  if (!phone) throw { status: 401, message: '' };
  const n = stamp();
  let status, data, reached = false;   // reached: the page's own address answered (the Mac, or a relay for it)
  try {
    const res = await send(phone, n, method, path, body, signal);
    reached = true;
    if (res.ok) ({ status, body: data } = await unseal(phone.key, 'r' + n, (await res.json()).box));
    else status = res.status;
  } catch {
    throw { status: 0, message: '', reached };
  }
  if (status >= 400) throw { status: status >= 500 ? 0 : status, message: data?.error ?? '', reached };
  return data ?? null;
}

/** One request using the pairing it started with. An old reply can't disconnect a newer pairing. */
export async function api(method, path, body, signal) {
  const phone = me;
  try { return await request(phone, method, path, body, signal); }
  catch (error) {
    if (error.status === 401 && phone === me && !signal?.aborted) on.unpaired();
    throw error;
  }
}

export const paired = mac => !!(candidate ?? me) && (!mac || (candidate ?? me).mac === mac);
export const recovering = () => !!candidate;
const id = agent => encodeURIComponent(agent);
const importKey = bytes => crypto.subtle.importKey('raw', bytes, 'AES-GCM', false, ['encrypt', 'decrypt']);

// Keep the previous pairing until the new Mac confirms the phone's own key.
async function finishPair(phone, accepted) {
  await store('readwrite', entries => {
    if (accepted) entries.put(phone, 'pairing');
    return entries.delete('candidate');
  });
  if (accepted) me = phone;
  candidate = null;
}

/** After an interrupted pairing the Mac may already have consumed the QR. Ask it with the saved device key. */
export function recoverPair() {
  return pairingLock(async () => {
    const phone = await kept('candidate');
    if (!phone) {
      candidate = null;
      me = await kept('pairing');
      return;
    }
    try { await request(phone, 'GET', 'agents'); }
    catch (error) {
      if (error.status === 401) await finishPair(phone, false);
      throw error;
    }
    await finishPair(phone, true);
  });
}

/** link: what follows #pair= in the pairing link, "<mac>.<key>". Only the generated device key is persisted. */
export function pair(link, name) {
  return pairingLock(async () => {
    const match = /^([\w-]{16,64})\.([\w-]{43})$/.exec(link);
    if (!match) throw { status: 401 };
    const mac = match[1], device = encode(crypto.getRandomValues(new Uint8Array(16)));
    const invite = { mac, device, key: await importKey(decode(match[2])) };
    const bytes = crypto.getRandomValues(new Uint8Array(32));
    const phone = { mac, device, key: await importKey(bytes) };
    await store('readwrite', entries => entries.put(phone, 'candidate'));
    candidate = phone;
    try {
      const answer = await request(invite, 'POST', 'pair', { name, key: encode(bytes) });
      if (answer?.rekeyed !== true) {
        // Older Macs may have kept the invitation key. Remove that enrollment.
        await request(invite, 'POST', 'unpair').catch(() => {});
        throw { status: 426 };
      }
    } catch (error) {
      if (error.status) await finishPair(phone, false);
      throw error;
    }
    await finishPair(phone, true);
  });
}
export function unpair() {
  return pairingLock(async () => {
    const phone = me;
    await api('POST', 'unpair');
    if ((await kept('pairing'))?.device === phone.device) await store('readwrite', entries => entries.delete('pairing'));
    me = null;
  });
}
export const list = signal => api('GET', 'agents', undefined, signal);
// `seen`: the conversation the page shows (`conversation`), so an unchanged one comes back as `same` alone.
export const get = (agent, signal, seen) => api('GET', `agents/${id(agent)}`, seen ? { seen } : undefined, signal);
export const choose = (agent, answer, question, questionId) => api('POST', `agents/${id(agent)}/choose`, { answer, question, questionId });
export const reply = (agent, text) => api('POST', `agents/${id(agent)}/reply`, { text });
export const read = agent => api('POST', `agents/${id(agent)}/read`);
/** A photo's bytes (a JPEG) for the agent, in parts one after another: a call is at most 128 KB, sealed and in base64. */
export const photoPart = 48 << 10;
export async function photo(agent, bytes) {
  const upload = encode(crypto.getRandomValues(new Uint8Array(9))), parts = Math.ceil(bytes.length / photoPart);
  for (let part = 0; part < parts; part++) {
    const data = encode(bytes.subarray(part * photoPart, (part + 1) * photoPart));
    await api('POST', `agents/${id(agent)}/photo`, { upload, part, parts, data });
  }
}
/** Stops what a working agent does, as Esc in its terminal: it stays, and waits. Only where `GET agents` says `stops: true`. */
export const stop = agent => api('POST', `agents/${id(agent)}/stop`);
/** `GET agents` may also carry `projects` [{id, name, icon, color?}], every project of the Mac, the ones with no agent too,
    and `kinds` [{id, name, default?}], the agents that can be started (`default`: the one Kelp starts by itself); an agent then has `projectId`. */
/** A project's icon as an address for an <img>, or null. Only a PNG or a JPEG is taken. */
export async function icon(project) {
  const { type, data } = await api('GET', `projects/${id(project)}/icon`);
  if (type !== 'image/png' && type !== 'image/jpeg') return null;
  return URL.createObjectURL(new Blob([Uint8Array.from(atob(data), c => c.charCodeAt(0))], { type }));
}
/** Starts an agent of that kind in the project with what it should do; resolves with {id}, the new agent's. */
export const start = (project, agent, prompt) => api('POST', `projects/${id(project)}/agents`, { agent, prompt });
/** What you typed for Agents Overview, the agent for every project; resolves with {id}, its one chat. `GET agents` says
    `overview: true` while it can be talked to; that chat then has `role: "overview"`, and one it started its id as `origin`. */
export const overview = text => api('POST', 'overview', { text });
// A project's open tasks; one written down to its inbox; an agent started on one, as ▶ does in Kelp.
export const tasks = project => api('GET', `projects/${id(project)}/tasks`);
export const addTask = (project, text) => api('POST', `projects/${id(project)}/tasks`, { text });
export const runTask = (project, task, agent) =>
  api('POST', `projects/${id(project)}/taskrun`, { path: task.path, id: task.id || undefined, line: task.line, agent });
// The rows of an extension's list panel, as its command prints them on the Mac now; and one of a row's actions, run there.
export const panel = (project, panel, signal) => api('GET', `projects/${id(project)}/panel`, { panel }, signal);
export const runInPanel = (project, panel, { at, runs }, item) => api('POST', `projects/${id(project)}/panelrun`, { panel, at, runs, item });
export const pushKey = () => api('GET', 'push/key');
export const subscribe = subscription => api('POST', 'push/subscribe', subscription);
export const unsubscribe = endpoint => api('DELETE', 'push/subscribe', { endpoint });

/** The Mac's events, shaped as an EventSource for the page: onopen, onerror, addEventListener, close. It doesn't
    reconnect by itself: the page does, after asking why it broke. */
export function events() {
  const stop = new AbortController(), heard = {};
  const stream = { onopen: null, onerror: null, addEventListener: (event, listener) => { heard[event] = listener; }, close: () => stop.abort() };
  (async () => {
    const phone = me;
    if (!phone) throw { status: 401 };
    const n = stamp(), res = await send(phone, n, 'GET', 'events', undefined, stop.signal);
    if (!res.ok || !res.body) throw { status: res.status, reached: true };
    stream.onopen?.(stop.signal);
    const reader = res.body.pipeThrough(new TextDecoderStream()).getReader();
    for (let lines = '', i = 0; ;) {
      const { done, value } = await reader.read();
      if (done) throw 0;
      lines += value;
      for (let at; (at = lines.indexOf('\n')) >= 0; lines = lines.slice(at + 1)) {
        if (!at) continue;   // an empty line keeps the connection alive
        const { event, data, revision } = await unseal(phone.key, `e${n}.${i++}`, JSON.parse(lines.slice(0, at)).box);
        heard[event]?.({ data: JSON.stringify(data), revision });
      }
    }
  })().catch(error => { if (!stop.signal.aborted) stream.onerror?.(error); });
  return stream;
}
