import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const page = readFileSync(new URL('../../Sources/Daemon/Resources/phone/app.js', import.meta.url), 'utf8');

/** The names in one of app.js's word lists, in order, without those of the lists inside it. */
function names(list) {
  const body = page.split(`\nconst ${list} = {`)[1].split('\n};')[0], found = [];
  let depth = 0, first = true;
  for (const [token, name] of body.matchAll(/\/\/.*|'(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*"|`[^`]*`|(\w+):|[{([\])},]/g)) {
    if ('{(['.includes(token)) depth++;
    else if ('})]'.includes(token)) depth--;
    else if (name && first && !depth) found.push(name);
    if (!token.startsWith('//')) first = token === ',';
  }
  return found;
}

// In an object the later of two equal names wins, and git merges two branches that add the same one without a conflict.
test('every word of the page is listed once, in both languages', () => {
  const [english, russian] = [names('EN'), names('RU')];
  assert.ok(english.length > 100);
  assert.deepEqual(english.filter((name, i) => english.indexOf(name) !== i), []);
  assert.deepEqual(russian.filter((name, i) => russian.indexOf(name) !== i), []);
  assert.deepEqual(russian.toSorted(), english.toSorted());
});
