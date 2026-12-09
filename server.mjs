import http from 'node:http';
import { readFile, realpath } from 'node:fs/promises';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const types = {
  '.html': 'text/html', '.css': 'text/css', '.js': 'text/javascript',
  '.svg': 'image/svg+xml', '.png': 'image/png', '.webp': 'image/webp',
  '.jpg': 'image/jpeg', '.woff2': 'font/woff2', '.woff': 'font/woff', '.gif': 'image/gif',
};

export async function createSiteServer(directory = process.cwd()) {
  const root = await realpath(directory);
  return http.createServer(async (request, response) => {
    try {
      const pathname = decodeURIComponent(new URL(request.url, 'http://localhost').pathname);
      const route = pathname === '/' ? '/index.html' : pathname === '/pt' ? '/pt.html' : pathname;
      if (!['/index.html', '/pt.html'].includes(route) && !/^\/assets\/[a-f0-9]+\.[a-z0-9]+$/.test(route)) {
        throw new Error('Non-public route');
      }
      const file = path.join(root, route);
      if (await realpath(file) !== file) throw new Error('Redirected file path');
      const data = await readFile(file);
      response.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'application/octet-stream' });
      response.end(data);
    } catch {
      response.writeHead(404);
      response.end('Not found');
    }
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  const port = Number(process.env.PORT) || 5173;
  const server = await createSiteServer();
  server.listen(port, '0.0.0.0', () => console.log('ChargeGarden site: http://localhost:' + port));
}
