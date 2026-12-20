// "Find my friends": turn Threads usernames into feeds to follow.
// Threads has no API for who you follow, and doesn't publish anyone's bio link, so this works from
// what is public: the following list in your own data export, and each person's bio text. Any site
// or email domain mentioned in a bio is checked for a feed with the same discovery as the Follow box.
import { lookup } from 'node:dns/promises';
import { isIP } from 'node:net';
import { resolveFeedUrl } from './fetcher.js';

const UA = 'aRSS/0.1 (+personal feed reader)';
const NAME = /^[a-z0-9._]{1,30}$/i;

// Usernames from a Threads/Instagram "Download your information" following file (JSON), or from
// pasted text: one username, @username or profile URL per line.
export function parseFollowing(text) {
  const names = new Set();
  const add = (n) => { n = String(n || '').trim().replace(/^@/, '').toLowerCase(); if (NAME.test(n)) names.add(n); };
  const fromUrl = (s) => s.match(/(?:threads\.(?:net|com)|instagram\.com)\/(?:_u\/)?@?([a-z0-9._]+)/i)?.[1];
  let json;
  try { json = JSON.parse(text); } catch { /* not JSON: a pasted list */ }
  if (json === undefined) {
    for (const line of String(text || '').split(/[\n,]+/)) add(fromUrl(line) || line);
    return [...names];
  }
  // Meta reshapes these files now and then, so walk everything rather than trust one layout:
  // entries carry the name as `value` or `title`, and/or a profile `href`.
  const walk = (v) => {
    if (Array.isArray(v)) return v.forEach(walk);
    if (!v || typeof v !== 'object') return;
    if (typeof v.href === 'string' && fromUrl(v.href)) add(fromUrl(v.href));
    else if (typeof v.value === 'string' && v.timestamp) add(v.value);
    if (typeof v.title === 'string' && Array.isArray(v.string_list_data)) add(v.title);
    Object.values(v).forEach(walk);
  };
  walk(json);
  return [...names];
}

// Hosts that never lead to someone's own feed: mail providers and the big platforms.
const SKIP = /(^|\.)(gmail|googlemail|icloud|me|mac|hotmail|outlook|live|msn|yahoo|aol|proton|protonmail|pm|hey|fastmail|threads|instagram|facebook|fb|x|twitter|tiktok|youtube|youtu|linkedin|bsky|snapchat|pinterest|spotify|apple|google|amazon|patreon|cash|venmo|paypal|onlyfans|wa|t)\.[a-z]+$|^(threads\.net|threads\.com|bit\.ly|tinyurl\.com|linktr\.ee|lnk\.bio|beacons\.ai)$/i;

const decode = (s) => String(s).replace(/&#x([0-9a-f]+);/gi, (_, h) => String.fromCodePoint(parseInt(h, 16)))
  .replace(/&#(\d+);/g, (_, d) => String.fromCodePoint(Number(d)))
  .replace(/&(amp|lt|gt|quot|apos|nbsp);/g, (_, n) => ({ amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ' }[n]));
const text = (html) => decode(String(html || '').replace(/<br\s*\/?>|<\/p>/gi, ' ').replace(/<[^>]+>/g, ''));

// Sites a bio points at: links, bare domains ("anildash.com/about") and email domains ("a@anildash.com").
export function bioSites(bio, max = 3) {
  const sites = [];
  for (const [, , host, path = ''] of String(bio || '').matchAll(/(https?:\/\/)?(?:[\w.+-]+@)?((?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,24})(\/[^\s,;)]*)?/gi)) {
    const h = host.toLowerCase().replace(/^www\./, '');
    if (SKIP.test(h) || /\.(jpe?g|png|gif|js|py|md|txt)$/.test(h)) continue;
    const site = `${h}${path.replace(/[.!?]+$/, '').replace(/^\/$/, '')}`;
    if (!sites.some((s) => s.split('/')[0] === h)) sites.push(site);
    if (sites.length >= max) break;
  }
  return sites;
}

// Bio links come from strangers, so only ever connect to public internet addresses.
const PRIVATE = [/^127\./, /^10\./, /^192\.168\./, /^172\.(1[6-9]|2\d|3[01])\./, /^169\.254\./, /^100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\./, /^0\./, /^(22[4-9]|2[3-5]\d)\./, /^::1?$/, /^f[cd]/i, /^fe[89ab]/i, /^::ffff:/i];
export const isPrivateIp = (ip) => PRIVATE.some((r) => r.test(ip));
export async function isPublicHost(host) {
  const addrs = isIP(host) ? [{ address: host }] : await lookup(host, { all: true }).catch(() => []);
  return addrs.length > 0 && addrs.every((a) => !isPrivateIp(a.address));
}

// The parts of a Threads profile page's link-preview tags we use. Its description reads
// "23.8K Followers • 1.7K Threads • <bio>. See the latest conversations with @user."
export function parseThreadsMeta(html) {
  const meta = (p) => { const m = html.match(new RegExp(`<meta property="og:${p}" content="([^"]*)"`)); return m ? decode(m[1]) : ''; };
  const desc = meta('description');
  if (!desc) return null;
  return {
    name: meta('title').replace(/\s*\(@[^)]*\).*$/, ''),
    avatar: meta('image'),
    // Long bios are cut short, sometimes part-way through the trailing sentence.
    bio: desc.replace(/^.*?Threads\s*•\s*/, '').replace(/\.?\s*See the latest conversations[\s\S]*$/, '').replace(/\.\.\.$/, '').trim(),
  };
}

const get = (url, headers = {}) => fetch(url, { headers: { 'User-Agent': UA, ...headers }, signal: AbortSignal.timeout(10000) });

// A person's name, avatar and bio. Fediverse first (the full bio, for people who share to the
// fediverse, as seen by mastodon.social), then the Threads profile page (a shortened bio, for anyone public).
async function profileOf(user) {
  try {
    const r = await get(`https://mastodon.social/api/v1/accounts/lookup?acct=${user}@threads.net`);
    if (r.ok) {
      const a = await r.json();
      return { name: a.display_name, avatar: a.avatar, bio: [text(a.note), ...(a.fields || []).map((f) => text(f.value))].join(' '), source: 'fediverse' };
    }
    await r.arrayBuffer();
  } catch { /* try Threads itself */ }
  const r = await get(`https://www.threads.com/@${user}`, { Accept: 'text/html' });
  const p = r.ok ? parseThreadsMeta((await r.text()).slice(0, 400000)) : (await r.arrayBuffer(), null);
  return p && { ...p, source: 'threads' };
}

// Sites from a Mastodon account's profile links (the ones Mastodon verified with rel="me" first) and bio.
export function mastodonSites(a) {
  const fields = [...(a.fields || [])].sort((x, y) => !!y.verified_at - !!x.verified_at);
  return bioSites([...fields.map((f) => text(f.value)), text(a.note)].join(' '));
}

// Most people keep their site in Threads' link field, which isn't public. People who blog often use the
// same username on Mastodon or Bluesky, whose profiles are public, so look there too. It could be a
// different person with the same name: the page shows where each feed came from before you follow.
async function elsewhere(user) {
  const tries = [
    get(`https://mastodon.social/api/v1/accounts/lookup?acct=${user}`).then(async (r) => {
      if (!r.ok) return (await r.arrayBuffer(), null);
      const a = await r.json();
      return { via: 'Mastodon', profile: a.url, sites: mastodonSites(a), person: mastodonPerson(a) };
    }),
    get(`https://public.api.bsky.app/xrpc/app.bsky.actor.getProfile?actor=${user}.bsky.social`).then(async (r) => {
      if (!r.ok) return (await r.arrayBuffer(), null);
      const a = await r.json();
      return { via: 'Bluesky', profile: `https://bsky.app/profile/${a.handle}`, sites: bioSites(a.description), person: blueskyPerson(a) };
    }),
  ];
  return (await Promise.allSettled(tries)).map((t) => t.value).filter(Boolean);
}

// Check sites in order, one feed per site.
async function feedsFrom(sites, via, profile, seen) {
  const feeds = [];
  for (const site of sites) {
    const host = site.split('/')[0];
    if (seen.has(host)) continue;
    seen.add(host);
    try {
      if (!(await isPublicHost(host))) continue;
      feeds.push({ site, url: await resolveFeedUrl(site), via, profile });
    } catch { /* that site has no feed (or is down); try the next */ }
  }
  return feeds;
}

export async function lookupFriend(user) {
  if (!NAME.test(user)) throw new Error('Not a Threads username');
  const out = { user, profile: `https://www.threads.com/@${user}`, sites: [], feeds: [] };
  const [p, others] = await Promise.all([profileOf(user).catch((e) => { out.error = e.message; return null; }), elsewhere(user)]);
  if (p) Object.assign(out, { name: p.name, avatar: p.avatar, bio: p.bio, source: p.source });
  const seen = new Set();
  const bio = p ? bioSites(p.bio) : [];
  out.sites.push(...bio);
  out.feeds.push(...await feedsFrom(bio, 'Threads bio', out.profile, seen));
  // Only when their own Threads bio led nowhere: the same username elsewhere is a weaker match.
  // Their posts there can be followed on the Social timeline, flagged as a same-username guess.
  for (const o of others) if (o.person.rss) out[o.person.network] = { ...o.person, guess: true };
  if (!out.feeds.length) for (const o of others) {
    out.sites.push(...o.sites.filter((s) => !out.sites.includes(s)));
    out.feeds.push(...await feedsFrom(o.sites, o.via, o.profile, seen));
  }
  const status = out.feeds.length ? 'found' : !p ? 'no-profile' : out.sites.length ? 'no-feed' : 'no-site';
  return { ...out, status };
}

// ---- Your Mastodon and Bluesky follows, for the Social timeline ----

const MAX_FOLLOWS = 3000;

// "@si@mastodon.social", "si@mastodon.social" or "https://mastodon.social/@si" → { user, host }.
export function parseMastodonHandle(input) {
  const s = String(input || '').trim();
  let m = s.match(/^@?([a-z0-9_]+)@([a-z0-9.-]+\.[a-z]{2,})$/i);
  if (m) return { user: m[1], host: m[2].toLowerCase() };
  m = s.match(/^https?:\/\/([a-z0-9.-]+\.[a-z]{2,})\/@([a-z0-9_]+)\/?$/i);
  if (m) return { user: m[2], host: m[1].toLowerCase() };
  throw new Error('Enter your Mastodon handle, like @you@mastodon.social');
}

// Mastodon's own export (Preferences → Import and export → Follows), whose first column is each
// account's address: "Account address,Show boosts,…" then "someone@example.social,true,…".
// Pasted @user@host lines work too.
export function parseMastodonCsv(csv) {
  const people = [], seen = new Set();
  for (const line of String(csv || '').split(/\r?\n/)) {
    const m = line.split(',')[0].trim().match(/^@?([a-z0-9_]+)@([a-z0-9.-]+\.[a-z]{2,})$/i);
    if (!m || seen.has(m[0].toLowerCase())) continue;
    seen.add(m[0].toLowerCase());
    people.push(mastodonPerson({ username: m[1], acct: `${m[1]}@${m[2]}`, url: `https://${m[2].toLowerCase()}/@${m[1]}` }));
  }
  return people;
}

// The URL in a Link header's rel="next", e.g. `<https://x/api/v1/…?max_id=1>; rel="next"`.
export const nextLink = (header) => String(header || '').match(/<([^>]+)>;\s*rel="next"/)?.[1] ?? null;

// A Mastodon account as a person to follow. Mastodon (and Misskey and the like) publish
// public posts at <profile>.rss; other fediverse software, and Threads, don't.
export function mastodonPerson(a) {
  const profile = safeUrl(a.url);
  const host = profile && new URL(profile).hostname;
  const rss = profile && /\/@[^/]+$/.test(new URL(profile).pathname) && !/(^|\.)threads\.(net|com)$/.test(host) ? `${profile}.rss` : null;
  return {
    network: 'mastodon', user: String(a.username || ''), handle: `@${a.acct.includes('@') ? a.acct : `${a.acct}@${host}`}`,
    name: a.display_name || a.username, avatar: safeUrl(a.avatar), bio: text(a.note), profile, rss, sites: mastodonSites(a),
  };
}
const safeUrl = (u) => (/^https?:\/\//i.test(u || '') ? String(u) : null);

export async function mastodonFollowing(input) {
  const { user, host } = parseMastodonHandle(input);
  if (!(await isPublicHost(host))) throw new Error(`Can't reach ${host}`);
  const r = await get(`https://${host}/api/v1/accounts/lookup?acct=${user}`);
  if (!r.ok) { await r.arrayBuffer(); throw new Error(r.status === 404 ? `No account @${user}@${host}` : `${host} said ${r.status}`); }
  const me = await r.json();
  const people = [];
  let url = `https://${host}/api/v1/accounts/${encodeURIComponent(me.id)}/following?limit=80`;
  while (url && people.length < MAX_FOLLOWS) {
    const page = await get(url);
    if (!page.ok) { await page.arrayBuffer(); if (people.length) break; throw new Error(`${host} said ${page.status}`); }
    people.push(...(await page.json()).map(mastodonPerson));
    const next = nextLink(page.headers.get('link'));
    url = next && new URL(next).hostname === host ? next : null; // only ever follow pages on the same server
  }
  // An empty list from a profile that follows people means they've chosen to hide who they follow.
  // Many servers, mastodon.social included, now only show who someone follows to signed-in people.
  if (!people.length && me.following_count > 0)
    throw new Error(`${host} only shares who you follow with signed-in people. Export your follows instead (Preferences → Import and export → Data export → Follows, CSV) and choose that file.`);
  return { handle: `@${user}@${host}`, people };
}

// A Bluesky account as a person to follow. Every Bluesky profile has an RSS feed of its posts;
// addressing it by DID keeps it working if they change their handle.
export function blueskyPerson(a) {
  return {
    network: 'bluesky', user: a.handle.replace(/\.bsky\.social$/, ''), handle: a.handle,
    name: a.displayName || a.handle, avatar: safeUrl(a.avatar), bio: a.description || '',
    profile: `https://bsky.app/profile/${a.handle}`, rss: `https://bsky.app/profile/${a.did}/rss`, sites: bioSites(a.description),
  };
}

export async function blueskyFollowing(input) {
  const handle = String(input || '').trim().replace(/^@/, '').replace(/^https:\/\/bsky\.app\/profile\//, '').replace(/\/$/, '').toLowerCase();
  if (!/^[a-z0-9.-]+\.[a-z]{2,}$/.test(handle) && !/^did:plc:[a-z0-9]+$/.test(handle))
    throw new Error('Enter your Bluesky handle, like you.bsky.social');
  const people = [];
  let cursor = '';
  do {
    const r = await get(`https://public.api.bsky.app/xrpc/app.bsky.graph.getFollows?actor=${encodeURIComponent(handle)}&limit=100${cursor ? `&cursor=${encodeURIComponent(cursor)}` : ''}`);
    if (!r.ok) { await r.arrayBuffer(); if (people.length) break; throw new Error(r.status === 400 ? `No Bluesky account ${handle}` : `Bluesky said ${r.status}`); }
    const page = await r.json();
    people.push(...page.follows.map(blueskyPerson));
    cursor = page.follows.length ? page.cursor : '';
  } while (cursor && people.length < MAX_FOLLOWS);
  return { handle, people };
}
