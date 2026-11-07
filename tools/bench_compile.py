"""Compile-time benchmark: compile time and certified worst case against the
number of species and rules.

    python3 tools/bench_compile.py run  [--limit SECONDS] [--jobs N] [--quick]
    python3 tools/bench_compile.py plot

`run` compiles
  * synthetic models (with and without merging): S flat species (atoms) and R random constant-rate
    rules, a fifth unimolecular (A -> B on any neighbour) and the rest
    bimolecular (A + B -> C + D), the shape of an imported surface CRN with
    no structure in its species names;
  * the bundled models (rock-paper-scissors, the cavern models, the food
    web, the cavern world) and, if present, the surface CRN simulator's
    examples imported by `make scrn-examples` (out/scrn-examples/*.pl);
and records, per model, the wall-clock compile time (rdc.pl, including
loading and writing the module), the certified worst case per attempt
(tau_max, WebAssembly instructions), table bytes and state bits, in
bench/compile.json. A compile that exceeds the limit is recorded as such.
`plot` draws spec/fig-compile.pdf from bench/compile.json.
"""
import json, os, random, subprocess, sys, time, glob
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'out', 'bench-compile')
RESULTS = os.path.join(ROOT, 'bench', 'compile.json')

SPECIES = [4, 16, 64, 256, 1024, 4096]
RATIOS = [1, 4, 16]                     # rules per species
QUICK_SPECIES = [4, 16, 64, 256]


def synthetic(S, R, seed=1):
    """An rdc model with S atom species and R random rules."""
    rng = random.Random(seed * 1000003 + S * 31 + R)
    sp = [f's{i}' for i in range(S)]
    lines = [f'% synthetic: {S} species, {R} rules', 'world(vn).']
    lines += [f'cell({s}).' for s in sp]
    for _ in range(R):
        if rng.random() < 0.2:
            a, b = rng.choice(sp), rng.choice(sp)
            lines.append(f'r({a}, X, {b}, X, 0.25).')
        else:
            a, b, c, d = (rng.choice(sp) for _ in range(4))
            lines.append(f'r({a}, {b}, {c}, {d}, 1.0).')
    return '\n'.join(lines) + '\n'


def count_rules(path):
    with open(path) as f:
        return sum(1 for l in f if l.startswith('r('))


def compile_one(job, limit):
    name, src, kind, species, rules, extra = job
    outdir = os.path.join(OUT, name)
    t0 = time.monotonic()
    try:
        p = subprocess.run(['swipl', 'rdc.pl', '--', src, outdir] + extra, cwd=ROOT,
                           capture_output=True, text=True, timeout=limit)
        dt = time.monotonic() - t0
        if p.returncode != 0:
            return dict(name=name, kind=kind, species=species, rules=rules, status='error',
                        seconds=dt, error=(p.stderr or p.stdout)[-300:])
    except subprocess.TimeoutExpired:
        return dict(name=name, kind=kind, species=species, rules=rules, status='timeout', seconds=limit)
    meta = json.load(open(os.path.join(outdir, 'model.json')))
    cert = meta['certificate']
    return dict(name=name, kind=kind, species=species, rules=rules, status='ok', seconds=dt,
                tau_max=cert['total_worst_case_per_attempt'], attempt_worst=cert['attempt_worst_case'],
                table_bytes=meta['table_bytes'], state_bits=meta['state_bits'], states=meta['states'],
                cases=meta['cases'])


def jobs(quick):
    os.makedirs(os.path.join(OUT, 'src'), exist_ok=True)
    js = []
    for S in (QUICK_SPECIES if quick else SPECIES):
        for k in RATIOS:
            R = S * k
            src = os.path.join(OUT, 'src', f'syn_{S}_{R}.pl')
            with open(src, 'w') as f:
                f.write(synthetic(S, R))
            js.append((f'syn_{S}_{R}', src, 'synthetic', S, R, []))
            js.append((f'syn_{S}_{R}_nomerge', src, 'synthetic, no merging', S, R, ['--no-merge']))
    # bundled models: species = states of the compiled type (filled in after)
    for name, src, extra in [('rps', 'models/rps.pl', []), ('cavern_tiny', 'models/cavern_tiny.pl', []),
                             ('cavern_large', 'models/cavern_large.pl', []),
                             ('foodweb', 'models/foodweb/web.pl', []),
                             ('world', 'models/world/world.pl', ['--clocked'])]:
        js.append((name, os.path.join(ROOT, src), 'bundled', None, count_rules(os.path.join(ROOT, src)), extra))
    for src in sorted(glob.glob(os.path.join(ROOT, 'out', 'scrn-examples', '*.pl'))):
        b = os.path.basename(src)[:-3]
        with open(src) as f:
            text = f.read()
        S, R = text.count('\ncell('), text.count('\nr(')
        js.append(('scrn_' + b, src, 'surface CRN example', S, R, []))
    return js


def run(argv):
    limit = float(argv[argv.index('--limit') + 1]) if '--limit' in argv else 600
    njobs = int(argv[argv.index('--jobs') + 1]) if '--jobs' in argv else 4
    js = jobs('--quick' in argv)
    print(f'{len(js)} compiles, limit {limit:.0f} s, {njobs} at a time', flush=True)
    res = []
    with ThreadPoolExecutor(njobs) as ex:
        for r in ex.map(lambda j: compile_one(j, limit), js):
            if r['species'] is None and r['status'] == 'ok':
                r['species'] = r['states']
            res.append(r)
            print(f"{r['name']:48} {r['status']:7} {r['seconds']:8.1f} s  "
                  f"species {r['species']}  rules {r['rules']}  tau_max {r.get('tau_max', '-')}", flush=True)
    os.makedirs(os.path.dirname(RESULTS), exist_ok=True)
    machine = subprocess.run(['uname', '-mrs'], capture_output=True, text=True).stdout.strip()
    with open(RESULTS, 'w') as f:
        json.dump(dict(machine=machine, limit_seconds=limit, parallel_jobs=njobs, results=res), f, indent=1)
    print('wrote', RESULTS)


def plot(argv):
    import matplotlib
    matplotlib.use('Agg')
    import matplotlib.pyplot as plt
    data = json.load(open(RESULTS))
    rs = data['results']
    fig, axs = plt.subplots(1, 2, figsize=(7.2, 3.3))
    colors = {1: '#4C78A8', 4: '#F58518', 16: '#54A24B'}
    for kind, ls, mfc in (('synthetic', '-', None), ('synthetic, no merging', '--', 'none')):
        for k in RATIOS:
            pts = sorted((r for r in rs if r['kind'] == kind and r['rules'] == k * r['species']),
                         key=lambda r: r['species'])
            ok = [r for r in pts if r['status'] == 'ok']
            lab = f'random, {k} rule{"s" if k > 1 else ""}/species' if kind == 'synthetic' else None
            for ax, key in ((axs[0], 'seconds'), (axs[1], 'tau_max')):
                ax.plot([r['species'] for r in ok], [r[key] for r in ok], ls, marker='o', ms=3.5,
                        color=colors[k], mfc=mfc, lw=1, label=lab if ax is axs[0] else None)
            to = [r for r in pts if r['status'] == 'timeout']
            if to:
                axs[0].plot([r['species'] for r in to], [r['seconds'] for r in to], '^', ms=6,
                            color=colors[k], mfc='none')
            er = [r for r in pts if r['status'] == 'error']
            if er:
                axs[0].plot([r['species'] for r in er], [r['seconds'] for r in er], 'x', ms=6, color=colors[k])
    axs[0].plot([], [], 'k--', marker='o', mfc='none', ms=3.5, lw=1, label='dashed: without merging')
    for kind, mk, col in (('surface CRN example', 's', '#B279A2'), ('bundled', 'D', '#333333')):
        pts = [r for r in rs if r['kind'] == kind]
        ok = [r for r in pts if r['status'] == 'ok']
        lab = 'surface CRN examples' if kind != 'bundled' else 'bundled models (species = states)'
        axs[0].plot([r['species'] for r in ok], [r['seconds'] for r in ok], mk, ms=4, color=col,
                    mfc='none', label=lab)
        axs[1].plot([r['species'] for r in ok], [r['tau_max'] for r in ok], mk, ms=4, color=col, mfc='none')
        to = [r for r in pts if r['status'] == 'timeout']
        if to:
            axs[0].plot([r['species'] for r in to], [r['seconds'] for r in to], '^', ms=6, color=col, mfc='none')
    axs[0].axhline(data['limit_seconds'], color='#999999', lw=0.6, ls=':')
    for ax in axs:
        ax.set_xscale('log'); ax.set_xlabel('species (states)')
        ax.grid(alpha=0.25, lw=0.5)
    axs[0].set_yscale('log'); axs[0].set_ylabel('compile time (s)')
    axs[1].set_yscale('log'); axs[1].set_ylabel(r'certified $\tau_{\max}$ (instructions)')
    axs[0].set_title('(a) compile time ($\\triangle$ over the limit, $\\times$ out of stack)', fontsize=8)
    axs[1].set_title('(b) worst case per attempt', fontsize=8)
    for ax in axs:
        ax.tick_params(labelsize=7); ax.xaxis.label.set_size(8); ax.yaxis.label.set_size(8)
    h, l = axs[0].get_legend_handles_labels()
    fig.tight_layout(rect=(0, 0.12, 1, 1))
    fig.legend(h, l, fontsize=6.5, frameon=False, loc='lower center', ncol=3)
    out = os.path.join(ROOT, 'spec', 'fig-compile.pdf')
    fig.savefig(out)
    fig.savefig(out[:-4] + '.png', dpi=200)
    print('wrote', out)


if __name__ == '__main__':
    {'run': run, 'plot': plot}[sys.argv[1]](sys.argv[2:])
