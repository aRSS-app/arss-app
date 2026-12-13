import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, writeFileSync, utimesSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { appPage } from '../src/page.js';

test('stamps the page version and changes it when the file changes', () => {
  const file = join(mkdtempSync(join(tmpdir(), 'arss-')), 'index.html');
  writeFileSync(file, '<meta name="arss-version" content="__ARSS_VERSION__"><p>one</p>');
  const page = appPage(file);
  const first = page();
  assert.match(first.version, /^[0-9a-f]{12}$/);
  assert.ok(first.html.includes(`content="${first.version}"`));
  assert.equal(page(), first); // unchanged file: no re-read

  writeFileSync(file, '<meta name="arss-version" content="__ARSS_VERSION__"><p>two</p>');
  utimesSync(file, new Date(), new Date(Date.now() + 5000)); // make sure the mtime moves
  const second = page();
  assert.notEqual(second.version, first.version);
  assert.ok(second.html.includes(`content="${second.version}"`));
});
