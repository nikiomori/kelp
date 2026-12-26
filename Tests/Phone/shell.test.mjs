import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = path => readFileSync(new URL('../../Sources/Daemon/Resources/phone' + path, import.meta.url), 'utf8');

test('a launch with no network finds the page and every script it imports', () => {
  const kept = read('/sw.js').match(/addAll\(\[([^\]]*)\]/)[1].match(/[^',\s]+/g);
  const needed = [...read('/index.html').matchAll(/(?:src|href)="(\/[^"]+\.(?:js|css|webmanifest))"/g)].map(m => m[1]);
  assert.ok(needed.includes('/app.js'));
  for (const file of needed.filter(f => f.endsWith('.js'))) for (const [, to] of read(file).matchAll(/^import .* from '([^']+)'/gm)) {
    const path = new URL(to, 'https://kelp.example' + file).pathname;
    if (!needed.includes(path)) needed.push(path);
  }
  assert.deepEqual(needed.filter(file => !kept.includes(file)), []);
});
