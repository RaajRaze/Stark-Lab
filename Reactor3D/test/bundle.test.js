import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile, stat } from 'node:fs/promises';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';

const here = dirname(fileURLToPath(import.meta.url));
const shipped = join(here, '..', '..', 'Resources', 'Reactor3D');

test('the page cannot reach the network or run code from anywhere but its own file', async () => {
  const html = await readFile(join(shipped, 'index.html'), 'utf8');
  const policy = html.match(/Content-Security-Policy"\s*content="([^"]+)"/)?.[1] ?? '';
  assert.match(policy, /default-src 'none'/, 'everything is blocked unless allowed below');
  assert.doesNotMatch(policy, /unsafe-eval/, 'no code from strings');
  assert.doesNotMatch(policy, /connect-src/, 'fetch and XHR stay blocked by default-src none');
  assert.doesNotMatch(policy, /https?:/, 'no web address is allowed');
  const sources = [...html.matchAll(/\b(?:src|href)="([^"]*)"/g)].map((match) => match[1]);
  assert.deepEqual(sources, ['reactor3d.js'], 'it loads exactly one script, from beside it');
});

test('the shipped files are all there, with Three.js\'s licence', async () => {
  for (const name of ['index.html', 'reactor3d.js', 'LICENSE-three.txt']) {
    assert.ok((await stat(join(shipped, name))).size > 100, name);
  }
  assert.match(await readFile(join(shipped, 'LICENSE-three.txt'), 'utf8'), /MIT License/);
  const size = (await stat(join(shipped, 'reactor3d.js'))).size;
  assert.ok(size < 1_500_000, `the bundle is ${size} bytes`);
});

test('the shipped bundle is exactly what the source builds, so it can never go stale', async () => {
  const result = await build({
    entryPoints: [join(here, '..', 'src', 'main.js')],
    bundle: true, minify: true, format: 'iife', target: ['safari16'], legalComments: 'none', write: false,
    outfile: 'reactor3d.js',
  });
  const fresh = result.outputFiles[0].text;
  const committed = await readFile(join(shipped, 'reactor3d.js'), 'utf8');
  assert.equal(committed, fresh, 'run `npm run build` in Reactor3D and commit the result');
});

test('the page only reports status through the one named channel', async () => {
  const main = await readFile(join(here, '..', 'src', 'main.js'), 'utf8');
  assert.equal([...main.matchAll(/messageHandlers\??\.(\w+)/g)].map((m) => m[1]).join(), 'starkStatus');
  assert.match(main, /'ready'/);
  assert.match(main, /'unsupported'/);
});
