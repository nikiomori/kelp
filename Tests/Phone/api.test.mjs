// node --test Tests/Phone/api.test.mjs
import assert from 'node:assert/strict';
import test from 'node:test';
import { agentFrom, screenText } from '../../Sources/Daemon/Resources/phone/js/api.js';

const ask = fields => agentFrom({ status: 'waiting', ask: { text: 'Allow npm test?', ...fields } }).ask;

test('a permission keeps what This Session would allow', () => {
  const asked = ask({ kind: 'permission', id: 'q', session: 'npm test commands' });
  assert.equal(asked.kind, 'permission');
  assert.equal(asked.session, 'npm test commands');
});

test('a followed pull request can wait: its No is Not Now', () => {
  assert.equal(ask({ kind: 'permission', id: 'q', later: true }).later, true);
  assert.equal(ask({ kind: 'permission', id: 'q' }).later, false);
  assert.equal(ask({ kind: 'question', later: true }).later, false);
});

test('This Session is offered only for a permission, and only in words', () => {
  assert.equal(ask({ kind: 'permission', id: 'q' }).session, null);
  assert.equal(ask({ kind: 'permission', id: 'q', session: 1 }).session, null);
  assert.equal(ask({ kind: 'permission', session: 'npm test commands' }).session, null);   // no id: a question
});

test('a question keeps the command it is about, a note and the keys of its answers', () => {
  const about = { choices: ['Yes', 'No'], whole: 'touch a &&\nls', note: 'Not reviewed', keys: ['y', 'n'] };
  const { choices, whole, note, keys } = ask({ kind: 'question', ...about });
  assert.deepEqual({ choices, whole, note, keys }, about);
  const none = ask({ kind: 'question', whole: 1, keys: ['y'] });   // keys of no answers
  assert.deepEqual([none.whole, none.note, none.keys], [null, null, null]);
});

test('an OpenBot bot is told from the agents Kelp runs', () => {
  assert.equal(agentFrom({ agent: 'openbot:ada' }).bot, true);
  for (const agent of ['claude', 'openbot', undefined]) assert.equal(agentFrom({ agent }).bot, false);
});

test('a dialog of several questions is kept whole, or not at all', () => {
  const one = { question: 'A?', several: false, options: [{ label: 'Yes', about: '' }] };
  const own = { question: 'B?', several: false, options: [] };   // answered in your own words
  assert.deepEqual(ask({ kind: 'question', questions: [one, own] }).questions, [one, own]);
  for (const questions of [[], [one, { question: 'B?' }], [{ question: 'A?', options: [{}] }], 'A?'])
    assert.equal(ask({ kind: 'question', questions }).questions, null);
});

test('what waits for the turn is a list of words, empty where the Mac names none', () => {
  assert.deepEqual(agentFrom({ next: ['go on', 1] }).next, ['go on']);
  assert.deepEqual(agentFrom({}).next, []);
  assert.deepEqual([{ held: 1 }, { held: '1' }, {}].map(raw => agentFrom(raw).held), [1, 0, 0]);
});

test("a terminal's rules and boxes don't wrap into lines of their own", () => {
  const rule = '─'.repeat(120), box = `╭${rule}╮\n│ hi${' '.repeat(100)}│\n╰${rule}╯\n\n`;
  assert.equal(screenText(box), `╭${'─'.repeat(30)}╮\n│ hi\n╰${'─'.repeat(30)}╯`);
  assert.equal(screenText('a │ b\n  - one\n--- ---'), 'a │ b\n  - one\n--- ---');
});
