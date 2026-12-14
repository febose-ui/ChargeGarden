import assert from 'node:assert/strict';
import { once } from 'node:events';
import { mkdir, mkdtemp, rm, symlink, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { createSiteServer } from '../server.mjs';

await mkdir('build', { recursive: true });
const fixture = await mkdtemp('build/site-check-');
let server;
try {
  const assets = path.join(fixture, 'assets');
  await mkdir(assets);
  await writeFile(path.join(fixture, 'index.html'), '<title>Fixture</title>');
  await writeFile(path.join(fixture, 'pt.html'), '<title>Fixture PT</title>');
  await writeFile(path.join(fixture, 'private-fixture.txt'), 'Synthetic local file');
  await writeFile(path.join(assets, 'a1b2.svg'), '<svg/>');
  await symlink('../private-fixture.txt', path.join(assets, 'abcd.svg'));
  server = await createSiteServer(fixture);
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const base = 'http://127.0.0.1:' + server.address().port;

  const cases = [
    ['/', 200, 'text/html', '<title>Fixture</title>'],
    ['/index.html', 200, 'text/html', '<title>Fixture</title>'],
    ['/pt', 200, 'text/html', '<title>Fixture PT</title>'],
    ['/pt.html', 200, 'text/html', '<title>Fixture PT</title>'],
    ['/assets/a1b2.svg', 200, 'image/svg+xml', '<svg/>'],
    ['/assets/ffff.png', 404, null, 'Not found'],
    ['/private-fixture.txt', 404, null, 'Not found'],
    ['/assets/abcd.svg', 404, null, 'Not found'],
  ];
  for (const [route, status, type, expected] of cases) {
    const response = await fetch(base + route);
    assert.equal(response.status, status, route);
    assert.equal(response.headers.get('content-type'), type, route);
    assert.equal(await response.text(), expected, route);
  }
  console.log(`Passed ${cases.length} HTTP route checks.`);
} finally {
  if (server?.listening) {
    server.close();
    server.closeAllConnections();
    await once(server, 'close');
  }
  await rm(fixture, { recursive: true, force: true });
}
