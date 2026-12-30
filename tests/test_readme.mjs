// README.md's listings are the models' own text. A listing is a Prolog block
// after a line that links to a file under models/; "..." on its own line stands
// for what it leaves out. Links to files of this repository must resolve, in
// README.md, CLAUDE.md, docs/ and index.html.
//   node tests/test_readme.mjs
import fs from 'node:fs'; import path from 'node:path';
import assert from 'node:assert/strict';
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
{
  const text = fs.readFileSync(path.join(root, 'README.md'), 'utf8').split('\n');
  let file = null, block = null, n = 0;
  for (const line of text) {
    if (block) {
      if (line !== '```') { block.push(line); continue; }
      const src = fs.readFileSync(path.join(root, file), 'utf8');
      for (const part of block.join('\n').split(/^\.\.\.$/m)) assert.ok(src.includes(part.trim()), `README.md: not in ${file}:\n${part.trim()}`);
      block = null; n++; continue;
    }
    const link = /\]\((models\/[\w/]+\.pl)\)/.exec(line);
    if (link) file = link[1];
    if (/^#/.test(line)) file = null;
    if (line === '```prolog' && file) block = [];
  }
  assert.ok(n >= 6, `README.md: only ${n} listings found`);
  console.log(`readme: ${n} listings in README.md match their files`);
}
{
  let n = 0;
  const pages = ['README.md', 'CLAUDE.md', 'index.html', ...fs.readdirSync(path.join(root, 'docs')).filter(f => f.endsWith('.md')).map(f => `docs/${f}`)];
  for (const page of pages) {
    const text = fs.readFileSync(path.join(root, page), 'utf8').replace(/^```[\s\S]*?^```$/gm, '');
    for (const [, a, b] of text.matchAll(/\]\(([^)\s]+)\)|(?:href|src)="([^"]+)"/g)) {
      const link = a || b; if (/^(https?:|mailto:|#)/.test(link)) continue;
      const file = path.join(root, path.dirname(page), link.replace(/[?#].*$/, ''));
      assert.ok(fs.existsSync(file), `${page}: broken link ${link}`); n++;
    }
  }
  console.log(`readme: ${n} links into the repository resolve, in ${pages.length} pages`);
}
