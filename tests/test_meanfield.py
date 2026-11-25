"""Tests of the mean-field and pair-approximation analyzer (rdmf.pl,
tools/meanfield.py, lib/rd_mf.pl).

    python3 tests/test_meanfield.py

* Classification: what the closures give for models with constant rates,
  time-dependent rates, dir/3 and non-exponential clocks; rdmf.pl and rdc.pl
  agree.
* Geology (a noisy voter model, whose mean-field equations are exact for the
  means): the stable fixed point has the exact cave and fertile fractions,
  and the pair approximation's cave/solid bond share lies between the exact
  value and mean field's.
* Time-dependent rates (a sinusoidal and a periodic piecewise-linear decay):
  both closures match exp(-k integral of r) at several times.
* dir/3 with all weights zero: that state never initiates.
"""
import json, math, os, subprocess, sys
import numpy as np
from scipy.integrate import quad

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'out', 'mf')
os.makedirs(OUT, exist_ok=True)
fails = 0

def check(cond, msg):
    global fails
    print(('ok   ' if cond else 'FAIL ') + msg)
    if not cond: fails += 1

def export(model):
    name = os.path.basename(model)[:-3]
    js = os.path.join(OUT, name + '.json')
    subprocess.run(['swipl', 'rdmf.pl', '--', model, js], cwd=ROOT, check=True, capture_output=True)
    return name, js

def analyze(js, t, extra=()):
    res = js[:-5] + f'_res_{t}.json'
    subprocess.run(['python3', 'tools/meanfield.py', js, '--pair', f'--t={t}', f'--json={res}', *extra],
                   cwd=ROOT, check=True, capture_output=True)
    return json.load(open(res))

# classification
expect = {'models/rps.pl': ('autonomous', True, 'isotropic'),
          'models/test/sinusoidal.pl': ('time-dependent', True, 'isotropic'),
          'models/test/daily_decay.pl': ('time-dependent', True, 'isotropic'),
          'models/runtumble.pl': ('autonomous', True, 'approximate'),
          'models/test/clocks_mixed.pl': ('autonomous', False, 'isotropic')}
for model, (mf, xr, pa) in expect.items():
    name, js = export(model)
    c = json.load(open(js))['class']
    check((c['mean_field'], c['exact_rates'], c['pair']) == (mf, xr, pa), f"{name}: {c['summary']}")
    rdc_out = os.path.join(OUT, 'rdc_' + name)
    subprocess.run(['swipl', 'rdc.pl', '--', model, rdc_out], cwd=ROOT, check=True, capture_output=True)
    c2 = json.load(open(os.path.join(rdc_out, 'model.json')))['mean_field']
    check(c2 == c, f"{name}: rdc.pl and rdmf.pl give the same classification")

# geology: exact means at the fixed point; pair approximation between exact and mean field
a_, eo, ef, ee, ed, k = 0.004, 2e-5, 2.5e-5, 2e-4, 6e-4, 4      # models/world/parameters.pl
c = eo / (eo + ef); f = ee * (1 - c) / (ee + ed + eo); m2 = k * (eo + ef) / a_
def green(r, n=100000):
    q = (np.arange(n) + 0.5) * np.pi / n; b = m2 + 4 - 2 * np.cos(q)
    return float(np.mean(np.cos(r * q) / np.sqrt(b * b - 4)))
iface_exact = 2 * c * (1 - c) * (1 - green(1) / green(0))
name, js = export('models/world/geology_alone.pl')
r = analyze(js, 40000)
states = r['states']
ic = next(i for i, s in enumerate(states) if 'cave' in s); iff = next(i for i, s in enumerate(states) if 'fertile' in s)
fp = [p['p'] for p in r['fixed_points'] if p['stable']]
check(len(fp) == 1 and abs(fp[0][ic] - c) < 1e-6 and abs(fp[0][iff] - f) < 1e-6,
      f"geology: mean-field fixed point cave {fp[0][ic]:.6f} (exact {c:.6f}), fertile {fp[0][iff]:.6f} (exact {f:.6f})")
P = np.array(r['pair']['pairs_end'])
share = 2 * sum(P[ic, j] for j in range(len(states)) if j != ic)
check(iface_exact < share < 2 * c * (1 - c),
      f"geology: pair-approximation cave/solid bond share {share:.4f} between exact {iface_exact:.4f} "
      f"and mean field {2 * c * (1 - c):.4f}")

# time-dependent decay: p_a(t) = p_a(0) exp(-k integral_0^t r), p_a(0) = 1/2 (no init/2)
w = 2 * math.pi / 10
def tri(t):
    x = t % 4
    return 1 - x if x < 1 else (0 if x < 3 else x - 3)
cases = {'models/test/sinusoidal.pl': lambda T: 0.15 * T + 0.1 * (1 - math.cos(w * T)) / w,
         'models/test/daily_decay.pl': lambda T: quad(lambda t: 0.05 + 0.4 * tri(t), 0, T,
                                                      points=[1, 3, 4, 5, 7], limit=200)[0]}
for model, integral in cases.items():
    name, js = export(model)
    for T in (1.5, 3, 7.5):
        r = analyze(js, T)
        exact = 0.5 * math.exp(-k * integral(T))
        mf, pa = r['trajectory_end'][0], r['pair']['end'][0]
        # the integrator steps across the kinks of periodic/3 at its tolerance
        tol = 1e-4 if 'daily' in name else 1e-5
        check(abs(mf / exact - 1) < tol and abs(pa / exact - 1) < tol,
              f"{name} t = {T}: mean field {mf:.6g}, pair {pa:.6g}, exact {exact:.6g}")

# dir/3 with all-zero weights: a never initiates
name, js = export('models/test/mute_dir.pl')
r = analyze(js, 0.5)
st = r['states']
pa_, pb_ = r['trajectory_end'][st.index('a')], r['trajectory_end'][st.index('b')]
check(abs(pa_ - 0.25) < 1e-9 and abs(pb_ / (0.25 * math.exp(-4 * 0.5)) - 1) < 1e-5,
      f"mute_dir: p_a {pa_:.6f} (constant 0.25), p_b {pb_:.6f} (exact {0.25 * math.exp(-2):.6f})")

# site reactions (tally/2): a rate linear in the count has the pair rule's
# mean field; Ising's stable fixed point solves the binomial balance
_, js_s = export('models/test/spread_site.pl'); _, js_p = export('models/test/spread_pair.pl')
rs_, rp_ = analyze(js_s, 30), analyze(js_p, 30)
bs_, bp_ = rs_['trajectory_end'][rs_['states'].index('b')], rp_['trajectory_end'][rp_['states'].index('b')]
check(abs(bs_ - bp_) < 1e-6, f"spread: site reaction {bs_:.6f} against pair reaction {bp_:.6f}")
name, js = export('models/test/ising.pl')
check(json.load(open(js))['class']['pair'] == 'none', "ising: no pair approximation for site reactions")
r = analyze(js, 30)
up = max(fp['p'][r['states'].index('up')] for fp in r['fixed_points'] if fp['stable'])
def balance(q, beta=0.7, k=4):
    s_ = 0.0
    for u in range(k + 1):
        w = math.comb(k, u) * q ** u * (1 - q) ** (k - u); h = 2 * u - k
        s_ += w * ((1 - q) / (1 + math.exp(-2 * beta * h)) - q / (1 + math.exp(2 * beta * h)))
    return s_
lo, hi = 0.9, 1 - 1e-12
for _ in range(200):
    mid = (lo + hi) / 2
    if balance(lo) * balance(mid) <= 0: hi = mid
    else: lo = mid
check(abs(up - lo) < 1e-6, f"ising: stable fixed point, up {up:.6f}; binomial balance {lo:.6f}")

print(f"{fails} failure(s)")
sys.exit(1 if fails else 0)
