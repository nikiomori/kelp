// A shared chat (chat.html#<mac>.<link>.<key>): reads it from the Mac every few seconds and shows what was asked and
// answered. The key stays in the fragment, which a browser sends nowhere.
import { markdown } from './md.js';
import { decode, importKey, seal, stamp, unseal } from './seal.js';

const EN = {
  viewOnly: 'View only', loading: 'Loading…', empty: 'Nothing here yet.',
  ended: 'This link no longer works. Ask for a new one.',
  away: "The Mac that shares this chat can't be reached. Trying again…",
};
const RU = {
  viewOnly: 'Только чтение', loading: 'Загрузка…', empty: 'Здесь пока ничего нет.',
  ended: 'Эта ссылка больше не работает. Попросите новую.',
  away: 'Mac, с которого открыт этот чат, недоступен. Пробуем снова…',
};
const ru = navigator.language?.startsWith('ru');
const S = ru ? RU : EN;
if (ru) document.documentElement.lang = 'ru';

const $ = id => document.getElementById(id);
const EVERY = 5000;
let link, seen, over = false, reading = false;

function say(text) { $('state').textContent = text; $('state').hidden = !text; }
function end() {
  over = true;
  $('a-reply').replaceChildren();
  $('title').textContent = '';
  document.title = 'Kelp';
  say(S.ended);
}

function show({ title, turns }) {
  const body = $('a-body'), atEnd = !seen || body.scrollHeight - body.clientHeight - body.scrollTop <= 24;
  document.title = $('title').textContent = title;
  $('a-reply').replaceChildren(...turns.map(turn => {
    const node = document.createElement(turn.role === 'user' ? 'p' : 'div');
    node.className = turn.role === 'user' ? 'asked' : 'said';
    node.append(...(turn.role === 'user' ? [turn.text] : markdown(turn.text)));
    return node;
  }));
  if (atEnd) body.scrollTop = body.scrollHeight;
}

async function read() {
  if (over || reading || document.hidden) return;
  reading = true;
  try {
    const n = stamp(), box = await seal(link.key, 'q', { n, method: 'GET', path: 'chat', body: { seen } });
    const res = await fetch('/api/call', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ mac: link.mac, device: link.id, box }),
    });
    if (res.status === 401) return end();
    // Many readers at once: the relay takes 32 calls at a time. Asked again in a moment, with nothing to say about it.
    if (res.status === 429) return void setTimeout(read, 300 + Math.random() * 1200);
    if (!res.ok) throw Error(res.status);
    const { status, body } = await unseal(link.key, 'r' + n, (await res.json()).box);
    if (status === 401) return end();
    if (status !== 200) throw Error(status);
    if (!body.same) {
      show(body);
      seen = body.conversation;
    }
    say($('a-reply').childElementCount ? '' : S.empty);
  } catch { say(S.away); } finally { reading = false; }
}

$('view-only').textContent = S.viewOnly;
say(S.loading);
const code = /^#([\w-]{16,64})\.([\w-]{16,32})\.([\w-]{43})$/.exec(location.hash);
if (code) {
  link = { mac: code[1], id: code[2], key: await importKey(decode(code[3])) };
  setInterval(read, EVERY);
  document.addEventListener('visibilitychange', read);
  addEventListener('hashchange', () => location.reload());   // another link opened in the same tab
  read();
} else end();
