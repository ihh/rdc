// Writes viewer/compiler/sources.json: the compiler's Prolog sources, worlds
// and models as {path: text}, which the browser mounts in its virtual files.
import fs from 'node:fs'; import path from 'node:path';
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const walk = d => fs.readdirSync(path.join(root, d), { withFileTypes: true }).flatMap(e =>
  e.isDirectory() ? walk(`${d}/${e.name}`) : e.name.endsWith('.pl') ? [`${d}/${e.name}`] : []);
const files = ['rdc.pl', ...['lib', 'worlds', 'models', 'viewer/compiler/extra'].flatMap(walk)].sort();
const out = Object.fromEntries(files.map(f => [f, fs.readFileSync(path.join(root, f), 'utf8')]));
fs.writeFileSync(path.join(root, 'viewer/compiler/sources.json'), JSON.stringify(out));
console.log(`viewer/compiler/sources.json: ${files.length} files`);
