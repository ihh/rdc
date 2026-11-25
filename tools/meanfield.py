#!/usr/bin/env python3
"""Mean-field analysis of a model exported by rdmf.pl.

    python3 tools/meanfield.py OUT.json [--ref=STATE] [--t=200] [--json=RESULT.json] [--pair]

With p_s the fraction of cells in state s and k the degree (rates are per
oriented bond, and each cell has k of them), the mean-field equations are

    dp_s/dt = k * sum over channels (A,B)->(C,D) at rate R of
              R p_A p_B ([C=s] + [D=s] - [A=s] - [B=s]).

The fractions sum to one, so the analysis uses reduced coordinates: every
state except a reference state (default: 'empty' if present, else the last).

Site reactions (tally/2: one cell changes, at a rate set by the counts of
its neighbours matching up to three patterns) add, for each row
(state A, counts n) -> C at rate R,

    dp_C/dt += R p_A P(n),   dp_A/dt -= R p_A P(n),

where P(n) is the chance that k independent neighbours, each in state s
with probability p_s, give the counts n: a sum over the multinomial
distribution of the neighbours' pattern masks. The pair approximation does
not include them yet.

Rates are constants, or (channels with "expr") Python expressions over t
written by rdmf.pl from the model's time-dependent rates. With time-dependent
rates the equations are non-autonomous: fixed points and stability are not
defined and are skipped; trajectories (both closures) are integrated with
the rates at each t. The model's classification (rd_mf) is printed first.

Reported:
  * every fixed point on the simplex, including those on faces where some
    states are absent, found by Newton's method from many starts on every
    face (all faces for up to 12 states);
  * for each, the eigenvalues of the full Jacobian. Directions in which an
    absent state could invade are included, so 'stable' means locally stable
    and uninvadable;
  * the trajectory from the model's init/2 distribution, and whether it
    settles to a fixed point or keeps oscillating.

With --pair, also the pair approximation (Matsuda et al. 1992): the state
is P[s,t], the probability that an oriented bond joins states s and t. A
channel (A,B)->(C,D) at rate R fires at R P[A,B] per bond and changes the
bond itself and, for each cell, the bonds to its k-1 other neighbours, whose
states are drawn from q(x|A) = P[A,x]/p_A (the closure: a neighbour's state
depends only on the cell, not on the cell's other neighbours).

Mean field is the well-mixed limit. On a lattice, correlations between neighbours
(clumping) can move or destroy these equilibria; compare with
tests/foodweb_run.mjs, which runs the lattice and a shuffled control.
"""
import itertools, json, math, sys
import numpy as np
from scipy.integrate import solve_ivp
from scipy.optimize import fsolve

def per(t, P, knots):
    """periodic/3: piecewise linear with period P through (time, value) knots,
    wrapping from the last knot to the first one period later."""
    x = t - P * math.floor(t / P)
    xs = [kx for kx, _ in knots] + [knots[0][0] + P]
    vs = [kv for _, kv in knots] + [knots[0][1]]
    if x < xs[0]: x += P
    for i in range(len(xs) - 1):
        if x <= xs[i + 1]:
            return vs[i] + (vs[i + 1] - vs[i]) * (x - xs[i]) / (xs[i + 1] - xs[i])
    return vs[-1]

def rate_function(T, k):
    """Rates per cell (per oriented bond times k) as a function of t. Constant
    channels carry "rate"; time-dependent ones carry "expr", Python source over
    t written by rdmf.pl from the model's own rate expression."""
    r0 = np.array([t.get('rate', 0.0) for t in T]) * k
    timed = [(i, t['expr']) for i, t in enumerate(T) if 'expr' in t]
    if not timed:
        return r0, None
    env = {n: getattr(math, n) for n in ('sin', 'cos', 'exp', 'sqrt', 'acos', 'pi')}
    env.update(abs=abs, min=min, max=max, per=per, __builtins__={})
    idx = np.array([i for i, _ in timed])
    fn = eval('lambda t: (' + ', '.join(e for _, e in timed) + ',)', env)
    def r(t):
        out = r0.copy(); out[idx] = np.array(fn(t)) * k; return out
    return r0, r

def load(path):
    m = json.load(open(path))
    S = len(m['states']); k = m['degree']
    T = m['terms']
    a = np.array([t['a'] for t in T], dtype=int); b = np.array([t['b'] for t in T], dtype=int)
    c = np.array([t['c'] for t in T], dtype=int); d = np.array([t['d'] for t in T], dtype=int)
    r, rt = rate_function(T, k)
    m['rate_t'] = rt
    # delta[i, s]: change in the count of state s when term i fires
    delta = np.zeros((len(T), S))
    for arr, sgn in ((c, 1), (d, 1), (a, -1), (b, -1)):
        np.add.at(delta, (np.arange(len(T)), arr), sgn)
    return m, S, a, b, r, delta

def layer_labels(names):
    """Field values of each state: c(a,b) -> ['1:a', '2:b']; an atom is its own value."""
    labels, st = [], []
    for nm in names:
        fs = [nm]
        if '(' in nm:
            body, fs, d, cur = nm[nm.index('(') + 1:-1], [], 0, ''
            for ch in body:
                if ch == '(': d += 1
                elif ch == ')': d -= 1
                if ch == ',' and d == 0: fs.append(cur); cur = ''
                else: cur += ch
            fs.append(cur)
        ls = []
        for f_, v in enumerate(fs):
            lab = f"{f_ + 1}:{v}"
            if lab not in labels: labels.append(lab)
            ls.append(labels.index(lab))
        st.append(ls)
    return labels, st

def make_f(S, a, b, r, delta):
    def f(p, rr=r):
        flux = rr * p[a] * p[b]
        return flux @ delta
    def jac(p):
        J = np.zeros((S, S))
        # d flux_i / d p_s = r_i (p_b [a=s] + p_a [b=s])
        for s in range(S):
            g = r * (p[b] * (a == s) + p[a] * (b == s))
            J[:, s] = g @ delta
        return J
    return f, jac

def site_terms(m, S, f, jac):
    """Add the site reactions (rdmf.pl "site") to f, and their derivative,
    by central differences, to jac."""
    st = m.get('site')
    if not st:
        return f, jac
    k, masks, P = m['degree'], st['masks'], st['patterns']
    rows = st['rows']
    A = np.array([r['a'] for r in rows], dtype=int); C = np.array([r['c'] for r in rows], dtype=int)
    R = np.array([r['rate'] for r in rows]); keys = [tuple(r['n']) for r in rows]
    bits = {mk: tuple((mk >> j) & 1 for j in range(P)) for mk in set(masks)}
    def counts(p):
        # P(n): k independent neighbours, each contributing its state's mask
        pi = {}
        for s_, mk in enumerate(masks): pi[mk] = pi.get(mk, 0.0) + p[s_]
        dist = {tuple([0] * P): 1.0}
        for _ in range(k):
            new = {}
            for n, w in dist.items():
                for mk, q in pi.items():
                    if q == 0.0: continue
                    nn = tuple(x + y for x, y in zip(n, bits[mk]))
                    new[nn] = new.get(nn, 0.0) + w * q
            dist = new
        return dist
    def fs(p):
        dist = counts(p)
        flux = R * p[A] * np.array([dist.get(n, 0.0) for n in keys])
        out = np.zeros(S); np.add.at(out, C, flux); np.add.at(out, A, -flux)
        return out
    def f2(p, *rest):
        return f(p, *rest) + fs(p)
    def jac2(p):
        J = jac(p).copy(); h = 1e-7
        for s_ in range(S):
            e = np.zeros(S); e[s_] = h
            J[:, s_] += (fs(p + e) - fs(p - e)) / (2 * h)
        return J
    return f2, jac2

def reduced(S, ref, f, jac):
    idx = [s for s in range(S) if s != ref]
    def full(x):
        p = np.zeros(S); p[idx] = x; p[ref] = 1 - x.sum(); return p
    def g(x): return f(full(x))[idx]
    def gj(x):
        J = jac(full(x))
        # p_ref = 1 - sum(x): column s gets J[:, s] - J[:, ref]
        return (J[:, idx] - J[:, [ref]])[idx, :]
    return idx, full, g, gj

def main():
    args = [x for x in sys.argv[1:] if not x.startswith('--')]
    opts = dict(x[2:].split('=', 1) for x in sys.argv[1:] if x.startswith('--') and '=' in x)
    m, S, a, b, r, delta = load(args[0])
    names = m['states']
    ref = names.index(opts['ref']) if 'ref' in opts else (names.index('empty') if 'empty' in names else S - 1)
    f, jac = make_f(S, a, b, r, delta)
    f, jac = site_terms(m, S, f, jac)
    idx, full, g, gj = reduced(S, ref, f, jac)
    n = len(idx)
    rng = np.random.default_rng(1)

    # layer values: c(a,b,...) contributes value a to field 1, b to field 2, ...
    labels, st_lab = layer_labels(names)
    L = len(labels)
    def marg(p):
        v = np.zeros(L)
        for s_, ls in enumerate(st_lab):
            for l in ls: v[l] += p[s_]
        return v

    rt = m['rate_t']
    faces, found = [], []
    if rt is None:
        # fixed points: Newton on every invariant face. A face is a set of absent
        # layer values (no fox anywhere, say); it counts only if no channel can
        # recreate an absent value from states that are present.
        term_out = list(zip(a, b, np.array([t['c'] for t in m['terms']]), np.array([t['d'] for t in m['terms']])))
        # a site reaction recreates C wherever A is (whatever the neighbours)
        term_out += [(r_['a'], r_['a'], r_['c'], r_['a']) for r_ in (m.get('site') or {}).get('rows', [])]
        faces, seen = [], set()
        for q in range(L + 1):
            for absent in itertools.combinations(range(L), q):
                Z = frozenset(s_ for s_ in range(S) if any(l in absent for l in st_lab[s_]))
                if Z in seen or len(Z) == S or ref in Z: continue
                seen.add(Z)
                if any(A not in Z and B not in Z and (C in Z or D in Z) for A, B, C, D in term_out): continue
                faces.append(sorted(idx.index(s_) for s_ in range(S) if s_ not in Z and s_ != ref))
        found = []
        for face in faces:
            for _ in range(16 if face else 1):
                x0 = np.zeros(n)
                if face:
                    w = rng.dirichlet(np.ones(len(face) + 1)); x0[face] = w[:-1]
                def gf(y):
                    x = np.zeros(n); x[face] = y; return g(x)[face]
                if face:
                    y, info, ok, _ = fsolve(gf, x0[face], full_output=True, xtol=1e-12)
                    if ok != 1: continue
                    x = np.zeros(n); x[face] = y
                else:
                    x = x0
                p = full(x)
                if p.min() < -1e-9 or np.abs(g(x)).max() > 1e-9: continue
                p = np.clip(p, 0, 1)
                if not any(np.abs(p - q).max() < 1e-6 for q, _ in found):
                    found.append((p, np.linalg.eigvals(gj(x))))
        found.sort(key=lambda t: (-int((marg(t[0]) > 1e-9).sum()), t[1].real.max()))

    cls = m.get('class')
    print(f"{m['model']}: {S} states, degree {m['degree']}" +
          (f", {len(faces)} invariant faces searched" if rt is None else ""))
    if cls:
        print('  ' + cls['summary'])
    if rt is None:
        print(f"\nfixed points ({len(found)}), as layer totals; stable = every Jacobian eigenvalue has negative real part")
    for p, ev in found:
        lead = ev.real.max()
        osc = np.abs(ev.imag[np.argmax(ev.real)])
        tag = 'stable' if lead < -1e-9 else ('marginal' if lead < 1e-9 else 'unstable')
        mv = marg(p)
        print(f"  {tag:9s} lead eig {lead:+.4f}{f' (period {2*np.pi/osc:.0f})' if osc > 1e-9 else '':13s} " +
              ', '.join(f"{labels[l]} {mv[l]:.3f}" for l in range(L) if mv[l] > 1e-9))

    # trajectory from init/2
    p0 = np.zeros(S)
    for e in m['init']: p0[names.index(e['state'])] += e['weight']
    if p0.sum() == 0: p0[:] = 1
    p0 /= p0.sum()
    Tend = float(opts.get('t', 200))
    sol = solve_ivp(lambda t, p: f(p) if rt is None else f(p, rt(t)), (0, Tend), p0, rtol=1e-8, atol=1e-10, dense_output=True)
    ts = np.linspace(Tend / 2, Tend, 400); P = sol.sol(ts)
    mean, amp = P.mean(axis=1), (P.max(axis=1) - P.min(axis=1)) / 2
    mm = marg(mean); ma = marg(P.max(axis=1)) - marg(P.min(axis=1))
    print(f"\ntrajectory from init/2, t = {Tend/2:.0f} to {Tend:.0f}: layer means (half-range of the states summed)")
    print('  ' + ', '.join(f"{labels[l]} {mm[l]:.3f}" for l in range(L)))
    near = [(np.abs(p - P[:, -1]).max(), p) for p, _ in found]
    if near and min(near, key=lambda t: t[0])[0] < 1e-3:
        print("  settles to the fixed point above with these densities")
    elif amp.max() > 1e-3:
        print("  still moving at the end: oscillating or slow (run longer with --t=)")

    pair = None
    if ('pair' in sys.argv[1:] or '--pair' in sys.argv) and m.get('site'):
        print("\npair approximation: not for site reactions (tally/2) yet")
    elif 'pair' in sys.argv[1:] or '--pair' in sys.argv:
        rate = (lambda t: r / m['degree']) if rt is None else (lambda t: rt(t) / m['degree'])
        pair = pair_approx(m, S, a, b, rate, names, ref, p0, float(opts.get('t', 200)))

    if 'json' in opts:
        json.dump({'states': names, 'reference': names[ref], 'class': cls,
                   'trajectory_end': P[:, -1].tolist(),
                   'fixed_points': [{'p': p.tolist(), 'lead': float(ev.real.max()),
                                     'stable': bool(ev.real.max() < -1e-9)} for p, ev in found],
                   'trajectory_mean': mean.tolist(), 'trajectory_halfrange': amp.tolist(),
                   'pair': pair},
                  open(opts['json'], 'w'))

def pair_approx(m, S, a, b, rate, names, ref, p0, Tend):
    """Integrate the pair approximation from an uncorrelated start; rate(t)
    is per oriented bond (not multiplied by k)."""
    k = m['degree']
    c = np.array([t['c'] for t in m['terms']]); d = np.array([t['d'] for t in m['terms']])
    def dP(P, t=0.0):
        P = P.reshape(S, S)
        p = P.sum(axis=1)
        q = np.divide(P, p[:, None], out=np.zeros_like(P), where=p[:, None] > 1e-14)   # q[s, x] = P[s,x]/p_s
        out = np.zeros((S, S))
        flux = rate(t) * P[a, b]
        for i in np.nonzero(flux > 0)[0]:
            A, B, C, D, F = a[i], b[i], c[i], d[i], flux[i]
            # the bond itself, both orientations
            out[A, B] -= F; out[B, A] -= F; out[C, D] += F; out[D, C] += F
            # the other k-1 bonds of each cell
            if A != C:
                w = F * (k - 1) * q[A]
                out[A, :] -= w; out[:, A] -= w; out[C, :] += w; out[:, C] += w
            if B != D:
                w = F * (k - 1) * q[B]
                out[B, :] -= w; out[:, B] -= w; out[D, :] += w; out[:, D] += w
        # per oriented bond: the counts change by the amounts above for each
        # event; events per bond = flux, and there are k bonds per cell, so
        # P (a fraction of k N bonds) changes at out / k ... times k events per cell / N
        return out.ravel()
    P0 = np.outer(p0, p0).ravel()
    sol = solve_ivp(lambda t, P: dP(P, t), (0, Tend), P0, rtol=1e-7, atol=1e-10, dense_output=True)
    ts = np.linspace(Tend / 2, Tend, 400); Ps = sol.sol(ts)
    singles = np.array([Ps[:, j].reshape(S, S).sum(axis=1) for j in range(len(ts))]).T
    mean, amp = singles.mean(axis=1), (singles.max(axis=1) - singles.min(axis=1)) / 2
    Pend = sol.y[:, -1].reshape(S, S); pend = Pend.sum(axis=1)
    clump = [float(Pend[s, s] / pend[s] ** 2) if pend[s] > 1e-9 else 0.0 for s in range(S)]
    # stability at the end point: numerical Jacobian on the upper triangle,
    # ignoring the zero eigenvalue of the conserved total
    iu = np.triu_indices(S)
    def g(u):
        P = np.zeros((S, S)); P[iu] = u; P = P + P.T - np.diag(np.diag(P))
        return dP(P.ravel(), Tend).reshape(S, S)[iu]
    u0 = Pend[iu]; J = np.zeros((len(u0), len(u0))); h = 1e-7
    for j in range(len(u0)):
        e = np.zeros(len(u0)); e[j] = h; J[:, j] = (g(u0 + e) - g(u0 - e)) / (2 * h)
    ev = np.linalg.eigvals(J); ev = ev[np.abs(ev) > 1e-7]
    lead = float(ev.real.max()) if len(ev) else 0.0
    labels, st_lab = layer_labels(names)
    mm = np.zeros(len(labels))
    for s_, ls in enumerate(st_lab):
        for l in ls: mm[l] += mean[s_]
    print(f"\npair approximation from init/2, t = {Tend/2:.0f} to {Tend:.0f}: layer means")
    print('  ' + ', '.join(f"{labels[l]} {mm[l]:.3f}" for l in range(len(labels))))
    if m['rate_t'] is None:
        print(f"  lead eigenvalue at the end point {lead:+.4f} ({'stable' if lead < -1e-6 else 'not stable'})")
    return {'mean': mean.tolist(), 'halfrange': amp.tolist(), 'clump': clump, 'lead': lead,
            'end': pend.tolist(), 'pairs_end': Pend.tolist()}

if __name__ == '__main__':
    main()
