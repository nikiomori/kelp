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

// The Mac names a photo sent from the phone by its file, and the agent puts a mark of its own in its place.
test('a picture sent is a word in its message', () => {
  const source = page.split('\nconst withoutPaths = ')[1].split(';\n')[0];
  const withoutPaths = new Function('S', `return ${source}`)({ photo: 'Photo' });
  for (const [sent, shown] of [
    ['/var/folders/T/kelp-0A1B2C3D.jpg Look', '[Photo] Look'], ['@/var/folders/T/kelp-0A1B2C3D.png', '[Photo]'],
    ['[Image #1] [Image #2]  Look', '[Photo] [Photo]  Look'], ['[Image 1] Look', '[Photo] Look'],
    ['[image: kelp-0A1B2C3D.jpg] Look', '[Photo] Look'], ['Look at [Image #1]', 'Look at [Image #1]'],
    ['Look at /p/kelp-look.jpg', 'Look at /p/kelp-look.jpg'],
  ]) assert.equal(withoutPaths(sent), shown);
});
