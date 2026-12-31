import { test } from 'node:test';
import assert from 'node:assert/strict';
import { bumpFromBody, nextVersion, noteFromBody, renderHtml, renderFeed, inject } from '../scripts/release-notes.js';

const r = { title: 'Like <posts>', summary: 'Tap the heart & keep it.', date: '2026-11-21T17:06:47Z', url: 'https://github.com/aRSS-app/arss-app/pull/4', number: 4, commit: '35a7a32' };

test('takes the note from a Release note section, ignoring comments and later headings', () => {
  const body = '## What changed\nStuff\n\n## Release note\n<!-- hint -->\nYou can now like posts.\nThey stay.\n\n## Testing\nnpm test';
  assert.equal(noteFromBody(body), 'You can now like posts. They stay.');
  assert.equal(noteFromBody('### Release notes\nLast section.'), 'Last section.');
  assert.equal(noteFromBody('## Release note\n<!-- hint -->\n'), '');
  assert.equal(noteFromBody('## Release note\nnone'), '');
  assert.equal(noteFromBody(null), '');
  assert.equal(noteFromBody('## Release note\nNew video.\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)'), 'New video.');
  assert.equal(noteFromBody('## Release note\nNew video.\n\n---\nFooter'), 'New video.');
});

test('takes the version bump from a Version section, defaulting to patch', () => {
  assert.equal(bumpFromBody('## Release note\nNew.\n\n## Version\n\nminor\n\n<!-- patch: a fix -->'), 'minor');
  assert.equal(bumpFromBody('## Version\n**Major**: new config'), 'major');
  assert.equal(bumpFromBody('## Version\nnone\n\n🤖 Generated'), 'none');
  assert.equal(bumpFromBody('## What changed\nA major tidy-up'), 'patch');
  assert.equal(bumpFromBody(null), 'patch');
  assert.equal(noteFromBody('## Release note\nNew.\n\n## Version\nminor'), 'New.');
});

test('raises versions by semver', () => {
  assert.equal(nextVersion('0.1.9', 'patch'), '0.1.10');
  assert.equal(nextVersion('0.1.9', 'minor'), '0.2.0');
  assert.equal(nextVersion('0.1.9', 'major'), '1.0.0');
});

test('renders escaped HTML with a UTC timestamp and PR and commit links', () => {
  const html = renderHtml([r]);
  assert.match(html, /Like &lt;posts&gt;/);
  assert.match(html, /21 Nov 2026, 17:06 UTC/);
  assert.match(html, /href="https:\/\/github.com\/aRSS-app\/arss-app\/pull\/4"/);
  assert.match(html, /href="https:\/\/github.com\/aRSS-app\/arss-app\/commit\/35a7a32"/);
  assert.doesNotMatch(html, /Earlier releases/);
  assert.doesNotMatch(html, /releases\/tag/);
  assert.match(renderHtml([{ ...r, version: '0.2.0' }]), /href="https:\/\/github.com\/aRSS-app\/arss-app\/releases\/tag\/v0.2.0"/);
  const many = Array.from({ length: 7 }, (_, i) => ({ ...r, number: i, url: r.url + i, date: `2026-11-1${i}T00:00:00Z` }));
  assert.match(renderHtml(many), /Earlier releases/);
});

test('renders an RSS feed, newest first', () => {
  const xml = renderFeed([r, { ...r, title: 'Newer', url: r.url + '0', date: '2026-12-01T00:00:00Z' }]);
  assert.match(xml, /<rss version="2.0"/);
  assert.ok(xml.indexOf('Newer') < xml.indexOf('Like &lt;posts&gt;'));
  assert.match(xml, /<pubDate>Sat, 21 Nov 2026 17:06:47 GMT<\/pubDate>/);
  assert.match(xml, /Tap the heart &amp; keep it./);
});

test('replaces only what sits between the markers, and again on re-render', () => {
  const page = 'a<!-- release-notes:start -->old<!-- release-notes:end -->b';
  const once = inject(page, 'NEW');
  assert.equal(inject(once, 'NEW'), once);
  assert.match(once, /^a<!-- release-notes:start -->\s+NEW\s+<!-- release-notes:end -->b$/);
  assert.throws(() => inject('no markers', 'x'));
});
