// node --test Tests/Phone/api.test.mjs
import assert from 'node:assert/strict';
import test from 'node:test';
import { agentFrom } from '../../Sources/Daemon/Resources/phone/js/api.js';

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

test('a dialog of several questions is kept whole, or not at all', () => {
  const one = { question: 'A?', several: false, options: [{ label: 'Yes', about: '' }] };
  assert.deepEqual(ask({ kind: 'question', questions: [one] }).questions, [one]);
  for (const questions of [[], [one, { question: 'B?', options: [] }], [{ question: 'A?', options: [{}] }], 'A?'])
    assert.equal(ask({ kind: 'question', questions }).questions, null);
});

test('what waits for the turn is a list of words, empty where the Mac names none', () => {
  assert.deepEqual(agentFrom({ next: ['go on', 1] }).next, ['go on']);
  assert.deepEqual(agentFrom({}).next, []);
});
