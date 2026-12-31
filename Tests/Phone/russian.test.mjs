// node --test Tests/Phone/russian.test.mjs
import assert from 'node:assert/strict';
import test from 'node:test';
import { readdirSync, readFileSync } from 'node:fs';
import { allowance, limit, note, sentence } from '../../Sources/Daemon/Resources/phone/js/russian.js';

const sources = new URL('../../Sources/', import.meta.url);
const swift = file => readFileSync(new URL(file, sources), 'utf8');
/** The quoted words in `code` that `form` finds, with what is put into them given: a number, or a name. */
const quoted = (code, form) => [...code.matchAll(form)].map(([, words]) =>
  words.replace(/\\\((?:follow\.)?(?:number|PRFollow\.most|Int\(Self\.panelWait\))\)/g, '12').replace(/\\\([\w.]+\)/g, '“lint”'));

// The words are found on the Mac by its code: a sentence changed there fails here, rather than being English again.
test('whatever the Mac says by itself is known in Russian', () => {
  const folder = new URL('Daemon/Phone/', sources);
  const refusals = readdirSync(folder).filter(name => name.startsWith('PhoneBridge'))
    .flatMap(name => quoted(readFileSync(new URL(name, folder), 'utf8'), /(?:\bfailed\(\d+, |body\["error"\] = \.string\()"((?:[^"\\]|\\.)*)"\)/g))
    // What only a page that isn't Kelp's hears, or no page shows.
    .filter(words => !/^Send \{|^No such (path|key)\.|^Not a push subscription|no longer (paired|shared)|^The Mac is stopping|^It has no icon/.test(words));
  const followed = quoted(swift('Daemon/Phone/PhoneAgent.swift'), /case \.[^:]+: "([^"]+)"/g).map(words => `#12: ${words}`);
  const asked = quoted(swift('Agents/ProgramStatus.swift').split('func ask(_ kind')[1].split('default:')[0], /: "([^"]+)"/g);
  const states = [...quoted(swift('Core/Values/Models.swift'), /compactingSummary = "([^"]+)"/g),
    ...quoted(swift('Daemon/Sessions/Live/LiveSessionState+Hooks.swift'), /noHooks = "([^"]+)"/g)];
  assert.ok(refusals.length > 18 && followed.length === 4 && asked.length === 3 && states.length === 2,
    `Found: ${[refusals, followed, asked, states].map(found => found.length)}`);
  assert.deepEqual([...refusals, ...followed, ...asked, ...states].filter(words => sentence(words) === words), []);

  const notes = quoted(swift('Core/Values/ChatNotice.swift').split('var words: String')[1], /case \.[^:]+: "([^"]+?)"\n/g)
    .filter(words => words.replace(/“lint”/g, '').trim());   // an answer, and what the agent's program said, are not Kelp's
  assert.ok(notes.length > 9, `Found: ${notes}`);
  assert.deepEqual(notes.filter(words => note(words) === words), []);
});

test('a name, a number and a command go into the Russian as they are', () => {
  for (const [said, russian] of [
    ['#12: 3 tries didn’t fix “lint”.', '#12: попыток: 3, но не исправлено: «lint».'],
    ['#12: the agent stopped and pushed no fix for the conflict with main.', '#12: агент остановился и не отправил исправление: конфликт с main.'],
    ['1 row in app_dev', 'app_dev, строк: 1'], ['2 statements changing 40 rows in app_dev', 'app_dev, запросов: 2, строк: 40'],
    ['Allow changing rows of orders in app_dev? Tried just now, it changed 3 rows.', 'Разрешить изменить orders в app_dev? Проба изменила строк: 3.'],
    ['npm test', 'npm test'], ['This agent is gone. Or is it?', 'This agent is gone. Or is it?'], ['', ''],
  ]) assert.equal(sentence(said), russian);
});

test('what This Session allows is all in Russian, or as it came', () => {
  for (const [words, russian] of [
    ['every edit', 'все правки'], ['npm test commands and every edit', 'команды npm test и все правки'],
    ['pages on kelp.dev, every use of Bash', 'страницы на kelp.dev и любое использование Bash'],
    ['files in ~/a, ~/b', 'файлы в ~/a, ~/b'], ['make a and b', 'make a and b'],
  ]) assert.equal(allowance(words), russian);
});

test('a limit has its name in Russian, and a model keeps its own', () => {
  assert.deepEqual(['5-hour', 'weekly', 'Opus weekly', 'usage', 'Opus usage', 'premium'].map(limit),
    ['5 часов', 'неделя', 'Opus неделя', '', 'Opus', 'premium']);
});

test('a notification is in the phone\'s language, and a chat\'s own name as it is', () => {
  const source = swift('Daemon/Resources/phone/sw.js');
  /** What the worker shows for a push with `title`, and with `body` where it is told one. */
  function shown(language, title, body = '') {
    const on = {}, titles = [];
    const self = { addEventListener: (type, answer) => { on[type] = answer; }, registration: { showNotification: (text, more) => titles.push(text + more.body) } };
    new Function('self', 'navigator', source)(self, { language });
    on.push({ data: { json: () => ({ title, body }) }, waitUntil() {} });
    return titles.join();
  }
  assert.equal(shown('ru-RU', 'Claude Code needs you'), 'Claude Code ждёт вас');
  assert.equal(shown('ru', 'Morning triage'), 'Morning triage');
  assert.equal(shown('en-GB', 'Codex finished'), 'Codex finished');
  assert.equal(shown('ru', 'Kelp', null), 'KelpАгенту нужны вы.');
  assert.equal(shown('de', 'Kelp', null), 'KelpAn agent needs you.');
  const news = quoted(swift('Daemon/Sessions/PhonePush.swift').split('let what =')[1].split('return (')[0], /"([^"]+)"/g);
  assert.equal(news.length, 4);
  assert.deepEqual(news.filter(words => shown('ru', 'Pi ' + words) === 'Pi ' + words), []);
});
