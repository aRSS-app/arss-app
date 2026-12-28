// Release notes for the landing page. site/releases.json is the record; this script renders it
// into site/index.html (between the release-notes markers) and site/releases.xml (an RSS feed).
// Adding a merged PR also raises the version in package.json, ready for the workflow to release.
//
//   node scripts/release-notes.js                 re-render from releases.json
//   node scripts/release-notes.js <event.json>    add a merged PR first (a GitHub pull_request event)
//
// A PR's note comes from a "## Release note" section in its description if it has one, else a
// summary written by Claude when ANTHROPIC_API_KEY is set, else the PR title alone. Its "## Version"
// section says how far to raise the version: major, minor, patch (the default) or none.
import { appendFileSync, readFileSync, writeFileSync } from 'node:fs';

const SITE = 'https://arss.app';
const FEED = `${SITE}/releases.xml`;
const SHOWN = 5; // on the page before "Earlier releases"
const file = (p) => new URL(`../site/${p}`, import.meta.url);
const read = (p) => readFileSync(file(p), 'utf8');

const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const when = (iso) => new Date(iso).toLocaleString('en-GB', { day: 'numeric', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit', timeZone: 'UTC' }) + ' UTC';
const repoOf = (url) => url.replace(/\/pull\/\d+$/, '');

// The text under a heading, up to the next heading.
function section(body, heading) {
  const m = String(body || '').replace(/<!--[\s\S]*?-->/g, '').match(new RegExp(`^#{1,4}\\s*${heading}\\s*$([\\s\\S]*?)(?=^#{1,4}\\s|$(?![\\s\\S]))`, 'im'));
  // Stop at a horizontal rule or a trailing sign-off such as "🤖 Generated with …".
  return m?.[1].split(/^\s*(?:-{3,}|\*{3,}|_{3,}|🤖.*)\s*$/m)[0].trim().replace(/\s*\n\s*/g, ' ') || '';
}

export function noteFromBody(body) {
  const text = section(body, 'release notes?');
  return text && !/^(n\/?a|none|-)$/i.test(text) ? text : '';
}

// Unrecognised or missing means patch, so a forgotten section still gets a release.
export const bumpFromBody = (body) => section(body, 'version').match(/^\W*(major|minor|patch|none)\b/i)?.[1].toLowerCase() ?? 'patch';

export function nextVersion(version, bump) {
  const [major, minor, patch] = version.split('.').map(Number);
  return { major: `${major + 1}.0.0`, minor: `${major}.${minor + 1}.0`, patch: `${major}.${minor}.${patch + 1}` }[bump];
}

// Raises the version in package.json and package-lock.json, and returns it.
function raiseVersion(bump) {
  const save = (p, json) => writeFileSync(file(p), JSON.stringify(json, null, 2) + '\n');
  const pkg = JSON.parse(read('../package.json')), lock = JSON.parse(read('../package-lock.json'));
  pkg.version = lock.version = lock.packages[''].version = nextVersion(pkg.version, bump);
  save('../package.json', pkg);
  save('../package-lock.json', lock);
  return pkg.version;
}

async function summarise(pr) {
  if (!process.env.ANTHROPIC_API_KEY) return '';
  try {
    const { default: Anthropic } = await import('@anthropic-ai/sdk');
    const client = new Anthropic();
    const res = await client.beta.messages.create({
      model: 'claude-opus-5-5',
      max_tokens: 2000,
      output_config: { effort: 'low' },
      betas: ['server-side-fallback-2026-07-01'],
      fallbacks: 'default',
      system: 'You write release notes for aRSS, a self-hosted RSS reader, for people who use it rather than develop it. Given a merged pull request, write one to three short sentences in plain British English saying what changed for the reader and why it helps. No jargon, file names, API routes or markdown. If nothing changes for users (tests, tooling, refactoring), say so in one sentence. Reply with the note only.',
      messages: [{ role: 'user', content: `Title: ${pr.title}\n\nDescription:\n${(pr.body || '').slice(0, 20000)}` }],
    });
    if (res.stop_reason === 'refusal') return '';
    return res.content.filter((b) => b.type === 'text').map((b) => b.text).join(' ').trim();
  } catch (e) {
    console.warn(`No Claude summary (${e.message}); using the PR title.`);
    return '';
  }
}

async function add(releases, eventPath) {
  const pr = JSON.parse(readFileSync(eventPath, 'utf8')).pull_request;
  if (!pr?.merged_at) throw new Error('Not a merged pull request event');
  // Running the workflow again for the same PR keeps the version it already has.
  const bump = bumpFromBody(pr.body);
  const version = releases.find((r) => r.url === pr.html_url)?.version ?? (bump === 'none' ? undefined : raiseVersion(bump));
  const entry = {
    title: pr.title.trim(),
    ...(version && { version }),
    summary: noteFromBody(pr.body) || await summarise(pr) || '',
    date: pr.merged_at,
    url: pr.html_url,
    number: pr.number,
    ...(pr.merge_commit_sha && { commit: pr.merge_commit_sha.slice(0, 7) }),
  };
  const rest = releases.filter((r) => r.url !== entry.url);
  console.log(`Release note for #${entry.number}: ${entry.title}${entry.summary ? ` - ${entry.summary}` : ''}`);
  // For the workflow's GitHub release step.
  if (version && process.env.GITHUB_OUTPUT) {
    appendFileSync(process.env.GITHUB_OUTPUT, `version=${version}\n`);
    writeFileSync(`${process.env.RUNNER_TEMP}/release.md`, `${entry.title} (#${entry.number})\n${entry.summary ? `\n${entry.summary}\n` : ''}`);
  }
  return [entry, ...rest];
}

const sorted = (releases) => [...releases].sort((a, b) => b.date.localeCompare(a.date));

export function renderHtml(releases) {
  const item = (r) => `
        <li class="release">
          <time datetime="${esc(r.date)}">${esc(when(r.date))}</time>
          <h3>${esc(r.title)}</h3>
          ${r.summary ? `<p>${esc(r.summary)}</p>` : ''}
          <p class="refs">${r.version ? `<a href="${esc(repoOf(r.url))}/releases/tag/v${esc(r.version)}">v${esc(r.version)}</a> · ` : ''}<a href="${esc(r.url)}">Pull request #${r.number}</a>${r.commit ? ` · <a href="${esc(repoOf(r.url))}/commit/${esc(r.commit)}"><code>${esc(r.commit)}</code></a>` : ''}</p>
        </li>`;
  const all = sorted(releases), recent = all.slice(0, SHOWN), older = all.slice(SHOWN);
  return `<ol class="releases">${recent.map(item).join('')}
      </ol>${older.length ? `
      <details class="earlier">
        <summary>Earlier releases</summary>
        <ol class="releases">${older.map(item).join('')}
        </ol>
      </details>` : ''}`;
}

export function renderFeed(releases) {
  const all = sorted(releases);
  const items = all.map((r) => `
    <item>
      <title>${esc(r.title)}</title>
      <link>${esc(r.url)}</link>
      <guid isPermaLink="true">${esc(r.url)}</guid>
      <pubDate>${new Date(r.date).toUTCString()}</pubDate>
      <description>${esc(r.summary || r.title)}</description>
    </item>`).join('');
  return `<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom">
  <channel>
    <title>aRSS release notes</title>
    <link>${SITE}/#releases</link>
    <atom:link href="${FEED}" rel="self" type="application/rss+xml"/>
    <description>What's new in aRSS, the self-hosted RSS reader with a social-style timeline.</description>
    <language>en-gb</language>
    <image><url>${SITE}/img/arss-icon.png</url><title>aRSS release notes</title><link>${SITE}/</link></image>${all[0] ? `
    <lastBuildDate>${new Date(all[0].date).toUTCString()}</lastBuildDate>` : ''}${items}
  </channel>
</rss>
`;
}

export function inject(page, html) {
  const re = /(<!-- release-notes:start -->)[\s\S]*?(<!-- release-notes:end -->)/;
  if (!re.test(page)) throw new Error('site/index.html has no release-notes markers');
  return page.replace(re, `$1\n      ${html}\n      $2`);
}

if (import.meta.url === `file://${process.argv[1]}`) {
  let releases = JSON.parse(read('releases.json'));
  if (process.argv[2]) releases = await add(releases, process.argv[2]);
  releases = sorted(releases);
  writeFileSync(file('releases.json'), JSON.stringify(releases, null, 2) + '\n');
  writeFileSync(file('releases.xml'), renderFeed(releases));
  writeFileSync(file('index.html'), inject(read('index.html'), renderHtml(releases)));
}
