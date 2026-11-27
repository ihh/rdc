// The sandbox's rule modules (models/sandbox/*.pl): what each declares in
// its header comments, which files a choice of modules includes, and the
// top-level file that includes them. Shared by viewer/sandbox.mjs and
// tests/test_sandbox.mjs; no DOM.
//
// A module's header is the run of `% key: value` lines at the top of its
// file (it ends at the first line of another form):
//   % sandbox: ID                 the module's name (the file is ID.pl)
//   % title: TEXT                 shown beside its checkbox
//   % about: TEXT                 one sentence
//   % needs: ID, ID               modules it builds on (included before it)
//   % bonds: yes                  it declares bonds (bond_dir/4)
//   % variant-with-bonds: ID      the file to use instead when any chosen
//                                 module has bonds (site reactions cannot
//                                 yet be combined with bonds)
//   % variant-of: ID              this file stands in for module ID (it is
//                                 not offered on its own)
//   % label: TERM = TEXT          the name of a palette entry (a state as
//                                 the compiler prints it, or a paint/3
//                                 tool), one line each
// A file without a `sandbox:` line (a part included by a module) is not a
// module.
export const DIR = 'models/sandbox';
export const DEFAULT = ['core', 'polymers', 'diamond', 'tendril', 'photons', 'hunters', 'boxes'];

export function parseHeader(text) {
  const h = {}, labels = {};
  for (const line of text.split('\n')) {
    const m = /^%\s*([a-z-]+):\s*(.*?)\s*$/.exec(line);
    if (!m) break;                      // (the header ends at the first other line)
    if (m[1] === 'label') { const [t, ...rest] = m[2].split('='); labels[t.trim()] = rest.join('=').trim(); }
    else h[m[1]] = m[2];
  }
  if (!h.sandbox) return null;
  const list = s => (s || '').split(',').map(x => x.trim()).filter(Boolean);
  return { id: h.sandbox, title: h.title || h.sandbox, about: h.about || '', needs: list(h.needs),
           bonds: h.bonds === 'yes', labels, withBonds: h['variant-with-bonds'] || null, variantOf: h['variant-of'] || null };
}

// {id: module} from the sources ({path: text}), in a stable order: core
// first, then the order of DEFAULT, then by name.
export function catalogue(sources) {
  const mods = {};
  for (const [p, text] of Object.entries(sources)) {
    if (!p.startsWith(DIR + '/') || p.slice(DIR.length + 1).includes('/')) continue;
    const h = parseHeader(text);
    if (h && p === `${DIR}/${h.id}.pl`) mods[h.id] = { ...h, path: p };
  }
  return mods;
}
export function offered(mods) {
  const rank = id => id === 'core' ? -1 : DEFAULT.includes(id) ? DEFAULT.indexOf(id) : 100;
  return Object.values(mods).filter(m => !m.variantOf)
    .sort((a, b) => rank(a.id) - rank(b.id) || a.id.localeCompare(b.id));
}

// The modules a choice includes, dependencies first (core always), each
// once, as {id, file, note}: file is the module's own unless a variant
// stands in. Unknown ids are dropped.
export function resolve(mods, chosen) {
  const order = [], seen = new Set();
  const visit = id => {
    if (seen.has(id) || !mods[id]) return;
    seen.add(id);
    for (const d of mods[id].needs) visit(d);
    order.push(id);
  };
  visit('core');
  for (const id of chosen) visit(id);
  const bonds = order.some(id => mods[id].bonds);
  return order.map(id => {
    const m = mods[id], v = bonds && m.withBonds && mods[m.withBonds];
    return v ? { id, file: v.path, note: `${m.title}: written as pair reactions, since site reactions cannot yet be combined with bonds` }
             : { id, file: m.path, note: null };
  });
}
// The modules that need `id`, directly or not (unchecking id unchecks them).
export function dependents(mods, id) {
  const out = new Set();
  let grew = true;
  while (grew) {
    grew = false;
    for (const m of Object.values(mods))
      if (!out.has(m.id) && m.needs.some(d => d === id || out.has(d))) { out.add(m.id); grew = true; }
  }
  return [...out];
}
// The top-level model: one include fact per file. The browser writes it
// beside the modules (prefix ''); elsewhere prefix is the modules' folder.
export function topSource(plan, prefix = '') {
  return `% A sandbox world: ${plan.map(p => p.id).join(', ')} (written by the sandbox page)\n` +
         plan.map(p => `include('${prefix}${p.file.slice(DIR.length + 1)}').\n`).join('');
}
// The chosen modules as a short string for a URL hash, and back.
export const encodeSet = ids => ids.filter(id => id !== 'core').join('+');
export const decodeSet = s => s.split(/[+,]/).map(x => x.trim()).filter(x => /^[a-z_]+$/.test(x));
