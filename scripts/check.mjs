import {readFile,access} from 'node:fs/promises';
import assert from 'node:assert/strict';
const html=await readFile('index.html','utf8');
const assets=[...new Set(html.match(/\/assets\/[a-f0-9]+\.[a-z0-9]+/g))];
for(const asset of assets) await access('.'+asset);
assert(html.includes('AlDente Free'));
assert(html.includes('Lifetime License'));
assert(html.includes('Search for your MacBook'));
console.log(`Passed 3 content checks and ${assets.length} local asset checks.`);

await import('./check-server.mjs');
