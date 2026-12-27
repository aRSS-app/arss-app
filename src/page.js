import { readFileSync, statSync } from 'node:fs';
import { createHash } from 'node:crypto';

// The release number shown in the sidebar credits.
const { version: release } = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'));

// The app page with a version stamped into it, so an open copy (say, a home-screen app iOS has kept
// suspended) can tell the server now has a newer one. Re-read only when the file changes, so edits
// to public/index.html still show up without a restart.
export function appPage(file) {
  let mtime, page;
  return () => {
    const { mtimeMs } = statSync(file);
    if (mtimeMs !== mtime) {
      // Stamped before hashing, so a new release also counts as an update.
      const html = readFileSync(file, 'utf8').replaceAll('__APP_VERSION__', release);
      const version = createHash('sha1').update(html).digest('hex').slice(0, 12);
      page = { version, html: html.replace('__ARSS_VERSION__', version) };
      mtime = mtimeMs;
    }
    return page;
  };
}
