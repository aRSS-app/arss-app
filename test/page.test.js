import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, writeFileSync, utimesSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { appPage } from '../src/page.js';

test('stamps the page version and changes it when the file changes', () => {
  const file = join(mkdtempSync(join(tmpdir(), 'arss-')), 'index.html');
  writeFileSync(file, '<meta name="arss-version" content="__ARSS_VERSION__"><p>one</p>');
  const page = appPage(file);
  const first = page();
  assert.ok(first.html.includes(`content="${first.version}"`));
  assert.equal(page(), first); // unchanged file: no re-read

  writeFileSync(file, '<meta name="arss-version" content="__ARSS_VERSION__"><p>two</p>');
  utimesSync(file, new Date(), new Date(Date.now() + 5000)); // make sure the mtime moves
  const second = page();
  assert.notEqual(second.version, first.version);
  assert.ok(second.html.includes(`content="${second.version}"`));
});

test('shows the release number from package.json', () => {
  const { version } = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'));
  const { html } = appPage(new URL('../public/index.html', import.meta.url).pathname)();
  assert.ok(html.includes(`>v${version}</a>`));
  assert.ok(!html.includes('__APP_VERSION__'));
});
