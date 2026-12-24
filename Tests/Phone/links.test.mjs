import test from 'node:test';
import assert from 'node:assert/strict';
import { webLink } from '../../Sources/Daemon/Resources/phone/js/links.js';

for (const [text, link] of [
  ['https://tide.example/a?b=c#d', 'https://tide.example/a?b=c#d'], [' http://tide.example \n', 'http://tide.example/'],
  ['tide.example/today', 'https://tide.example/today'], ['tide.example:8080', 'https://tide.example:8080/'],
  ['localhost:3000', 'https://localhost:3000/'], ['', null], [undefined, null], ['tides', null], ['1.5', null],
  ['high tide.example', null], ['See https://tide.example', null], ['javascript:alert(1)', null],
  ['file:///etc/passwd', null], ['data:text/html,hi', null], ['kelp://session/1', null], ['https://', null],
]) test(`${JSON.stringify(text)} is ${link ?? 'no link'}`, () => assert.equal(webLink(text), link));
