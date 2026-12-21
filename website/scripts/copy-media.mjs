// Copies the screenshots and recordings in the repository's doc/ folder into
// public/media/, so the site and the READMEs share one copy of each picture.
import { cpSync, mkdirSync, rmSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const from = fileURLToPath(new URL('../../doc/', import.meta.url));
const to = fileURLToPath(new URL('../public/media/', import.meta.url));
rmSync(to, { recursive: true, force: true });
mkdirSync(to, { recursive: true });
for (const folder of ['screenshots', 'recordings']) {
	cpSync(from + folder, to + folder, { recursive: true });
}
