import { readFileSync } from 'node:fs';

// The release number, raised by the release-notes workflow on each merged PR.
export const { version } = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'));
