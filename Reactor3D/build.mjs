// Bundles the scene and Three.js into one file the app can load offline, and copies the page beside it.
// Run with `npm run build`. The result goes in ../Resources/Reactor3D, which is checked in, so nobody
// needs Node just to build STARK LAB.
import { build } from 'esbuild';
import { copyFile, mkdir, readFile, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const out = join(here, '..', 'Resources', 'Reactor3D');
await mkdir(out, { recursive: true });

await build({
  entryPoints: [join(here, 'src', 'main.js')],
  bundle: true,
  minify: true,
  format: 'iife',
  target: ['safari16'],
  legalComments: 'none',
  outfile: join(out, 'reactor3d.js'),
  logLevel: 'info',
});
await copyFile(join(here, 'src', 'index.html'), join(out, 'index.html'));

// Three.js is MIT licensed, which asks that its notice travel with it.
const license = await readFile(join(here, 'node_modules', 'three', 'LICENSE'), 'utf8');
await writeFile(join(out, 'LICENSE-three.txt'), `Three.js (https://threejs.org) is included in reactor3d.js.\n\n${license}`);
console.log('Built Resources/Reactor3D');
