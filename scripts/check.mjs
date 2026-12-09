import {readFile,access} from 'node:fs/promises';
import assert from 'node:assert/strict';
const html=await readFile('index.html','utf8');
const assets=[...new Set(html.match(/\/assets\/[a-f0-9]+\.[a-z0-9]+/g))];
for(const asset of assets) await access('.'+asset);
assert(html.includes('Calm battery care'));
assert(html.includes('Charge limiter'));
assert(html.includes('Honest by design'));
assert(!/[Aa]l[ -]?[Dd]ente/.test(html),'the page must not reference other battery apps');
console.log(`Passed 4 content checks and ${assets.length} local asset checks.`);

await import('./check-server.mjs');
