# Pair approximation against lattice simulation: evaluation plan for rdc

Plan only. Nothing here has been run. All file paths under
`prolog-first-compiler/` are proposals; nothing in the repository was edited.

## Conventions used throughout

rdc rates are per oriented bond. A rule `r(A, B, C, D, R)` fires at R on each
ordered neighbour pair (A at site i, B at its neighbour), so:

* a one-cell event at per-cell rate X is `r(A, Y, C, Y, X/k)` for every Y,
  with k the degree of the world;
* a contagion in which each A-neighbour converts a B cell at rate X (per
  neighbour) is `r(A, B, A, C, X)`;
* a birth in which a cell reproduces at per-cell rate f and places the
  offspring on one of its k neighbours chosen uniformly is `r(A, B, A, A, f/k)`.

`tools/meanfield.py` builds mean field as dp_s/dt = k Σ R p_A p_B (...), and the
pair approximation with the closure q(x|A) = P[A,x]/p_A and the same k.
Its pair approximation integrates from the `init/2` product state with
`solve_ivp` defaults (RK45) and returns `mean`, `halfrange`, `clump`, `lead`,
`end` and `pairs_end` (read from the current source, commit 6d21e0d). For
bistable models this lands on one attractor only; the plan below asks for
several starts.

Quotation policy. Papers 1 (PNAS) and 3 (Scientific Reports) are CC BY 4.0
and are quoted more freely. Papers 2, 4 and 5 are not openly licensed, so
quotes from them are kept to short fragments and the rest is paraphrase with
a section or figure pointer.

## Sources and how they were obtained

| # | Fetched from | Status |
|---|---|---|
| 1 | Europe PMC full-text XML of PMC10636392 (PubMed page blocked by a cookie wall) | full main text; SI Appendix (a PDF) not fetched |
| 2 | WebFetch of PMC4947874, plus the NCBI BioC text of the same record | full text; formula bodies rendered as images are missing |
| 3 | bioRxiv blocked (WebFetch domain denied; curl got Cloudflare error 1015). Metadata and abstract from api.biorxiv.org; model text from the published version, Sci. Rep. 2020 (PMC7308365, Europe PMC XML), which api.biorxiv.org lists as the preprint's published DOI | the v1 preprint text itself is UNVERIFIED |
| 4 | PMC page behind a reCAPTCHA for WebFetch and curl; read in the user's Chrome through the extension (read only) | full main text; equation bodies (images) missing |
| 5 | APS abstract page (read in Chrome); body paywalled | abstract only; model details from a secondary source |

---

## Paper 1. Forest, grass, burning, ash (FGBA) cellular automaton

**Citation (verified, Europe PMC record and XML front matter).** Bert Wuyts and
Jan Sieber (2023). "Emergent structure and dynamics of tropical
forest-grassland landscapes." *Proceedings of the National Academy of Sciences
of the United States of America* 120(45): e2211853120.
doi:10.1073/pnas.2211853120. PMID 37903268, PMCID PMC10636392. CC BY 4.0.

### Model

* Lattice and time: "models the stochastic dynamics of tropical vegetation and
  fire on a square lattice and in continuous time." Simulated "via a Gillespie
  algorithm" on "N=100×100 (N=200×200 in Fig. 1) cells with periodic boundary
  conditions."
* Neighbourhood: "The latter type of interaction occurs over each four nearest
  neighbor connections of the indicated type. For example, fire will spread
  into a given grass cell with a rate ρg for each burning neighbor."
  So von Neumann, k = 4, per-neighbour additive rates.
* States: "each lattice cell can be in one of four states", forest (F),
  grass (G), burning (B) and ash (A).
* Transitions (Table 1, rates per year):

| Event | Kind | Rate |
|---|---|---|
| G→F, A→F (recruitment from long-distance seed or seed bank) | per cell | β = 2×10⁻⁴ |
| F→G (mortality) | per cell | γ = 2×10⁻² |
| G→B (ignition) | per cell | φ ∈ [0, 2]×10⁻⁴ |
| B→A (burn-out) | per cell | μ = 10⁶ |
| A→G (regrowth) | per cell | λ = 5 |
| GF→FF, AF→FF (short-range seeding) | per F neighbour | α = 3×10⁻² |
| GB→BB (fire into grass) | per B neighbour | ρg = 9×10⁶ |
| FB→BB (fire into forest) | per B neighbour | ρf = 1.11×10⁵ |

* Derived: "pg:=ρg/(ρg+μ)=0.9, pf:=ρf/(ρf+μ)=0.1" (Eq. 3).
* Ignition is scaled with system size: "We take fire ignition rate ϕ∼1/N such
  that fires spontaneously occur about once per year in the modeled area."
  Results are reported against φN, so φ per cell = φN / 10⁴ at 100×100.
* Updating: asynchronous, continuous time, exponential clocks.

### Mapping to rdc

Fits exactly: four states, every rate per cell or per neighbour additive,
k = 4, periodic square lattice.

```prolog
% models/pa/fgba.pl   (world(vn), k = 4)
world(vn).
cell(f). cell(g). cell(b). cell(a).
rate(beta, 2.0e-4).  rate(gamma, 2.0e-2). rate(alpha, 3.0e-2).
rate(lambda, 5.0).
% fast block, rescaled (see below); p_g = rg/(rg+mu) = 0.9, p_f = 0.1
rate(mu, 1000.0). rate(rg, 9000.0). rate(rf, 111.1).
phiN(0.5).                                   % swept; phi per cell = phiN / N
k(4). ncells(10000).

unary(g, f, beta). unary(a, f, beta). unary(f, g, gamma).
unary(b, a, mu).   unary(a, g, lambda).
r(X, Y, Z, Y, R) :- cell(Y), unary(X, Z, N), rate(N, V), k(K), R is V / K.
r(g, Y, b, Y, R) :- cell(Y), phiN(P), ncells(N), k(K), R is P / N / K.
r(f, g, f, f, R) :- rate(alpha, R).          % forest seeds grass
r(f, a, f, f, R) :- rate(alpha, R).          % forest seeds ash
r(b, g, b, b, R) :- rate(rg, R).             % fire into grass
r(b, f, b, b, R) :- rate(rf, R).             % fire into forest
init(g, 1).                                  % all-grass start; a second file starts at F = 0.83
```

Problems to flag:

* **Stiffness.** The fastest to slowest rate ratio is ρg/β = 4.5×10¹⁰. The
  kernel uniformizes against one global bound M (the harness converts time
  with `N*N*sim.deg*sim.M` attempts per unit time), so at the paper's rates a
  1,000-year run on 100×100 needs about 10⁴ · 4 · 9×10⁶ · 10³ ≈ 3.6×10¹⁴
  attempts, about 100 days at 40 M attempts/s. The plan rescales the fast
  block (μ, ρg, ρf) by a common factor, which keeps pg and pf fixed. The paper
  assumes ρg, ρf, μ ≫ λ and φN ≲ λ, and the macroscopic equation (Eq. 9)
  depends on the fast block only through pf (Eq. 4). Baseline μ = 10³
  (ρg = 9×10³, ρf = 111), check μ = 3×10² and μ = 3×10³ at three φN values.
  The run has to confirm that a grass-wide fire (about 100 cells across at
  front speed of order ρg cells per year) finishes well inside 1/λ = 0.2 y.
* **Feedback control.** The paper finds the saddle branch by making φ depend
  on [F](t) (Eq. 19). rdc rates cannot read global state, so the saddle branch
  is out of reach. Stable branches and the bistable range are bracketed by
  running from both initial conditions.
* **Finite size is part of the model.** φ ~ 1/N and fire extinction in a
  finite domain drive the result: the paper says the simple mean field fails
  because of "spontaneous fire extinction on the fast timescale" and that this
  "violates the mean-field assumption of large system size (N→∞)". The lattice
  must therefore be exactly 100×100. The pair approximation describes an
  infinite system and, with ρg ≫ μ, a burning fraction that never goes out, so
  it is expected to be strongly biased here for the same reason. This is a
  test of where the closure fails, not of whether it works.
* **Analyzer stiffness.** `pair_approx` integrates with RK45. With μ = 10³ this
  is slow but feasible; at the paper's rates it needs a stiff solver (BDF or
  LSODA), which `meanfield.py` does not offer yet.

### What the paper reports that can be reproduced

* Bistability above a critical ignition rate, "with alternative stable states
  grassland ([F]≈0) and forest ([F]≈0.83)" (Fig. 2A, 100×100).
* High-cover state from the timescale-separated mean field (Eq. 15):
  [F]₊* = 1 − γ/(4α) = 0.833, "in excellent agreement with simulations".
* Onset of bistability (Eq. 17): (φN)min = (α − γ/4)/pf = 0.25, which "agrees
  well with simulations (Fig. 2)".
* Low ignition (φN = 0.075): the "only stable steady state is a nearly closed
  canopy (reached after 300 y, Fig. 1H)", 200×200.
* Saddle starting points used: φN = 0.257 and 1.32 (Fig. 2B), and the columns
  of Fig. 4 at φN = 0.257, 0.38, 1.32.
* Forest aggregation: the simulated perimeter satisfies [FG] < 4[F](1−[F])
  (Eq. 14), with [xy] counting neighbour pairs normalized by N (Eq. 18).
* The mean-field comparison curves are in SI Appendix Figs. S2 and S3, which
  were not fetched; their values are UNVERIFIED.
* The upper end of the bistable range is in Fig. 2A only as a plot; no number
  was found in the text (UNVERIFIED).

### Comparison to run

* Sweep φN ∈ {0.05, 0.1, 0.2, 0.25, 0.3, 0.5, 0.8, 1.0, 1.3, 1.6, 2.0}
  (φN = 2.0 is the top of the paper's range, φ = 2×10⁻⁴ at N = 10⁴).
* Two initial conditions: all grass, and random F with weight 0.83 (rest G).
* Lattice 100×100 (as in the paper), plus 200×200 at φN = 0.075 to compare
  with Fig. 1 and at three other values to show the N dependence.
* Run 1,500 y, burn-in 500 y (forest relaxation time is of order
  1/(4α − γ) = 10 y near F = 0, and Fig. 1 needs 300 y to close).
  Sample every 1 y.
* 3 replicates per (φN, start).
* Observables: [F], [G], [A], [B]; [FG] per N and its ratio to 4[F][G]; pair
  correlation g_FF = P[F,F]/p_F²; fire count per year (number of G→B events,
  from the series of [B] spikes).
* Predictions on the same plot: mean field, pair approximation (started from
  both initial conditions), and the paper's Eq. 13 limits (0.833 and 0.25).
* Expected failure: the closure has no notion of a grass cluster or of a fire
  going out, so the bistable range and the low-cover branch will be wrong; the
  paper states forest aggregation "is particularly strong at the tipping
  threshold for forest collapse".

### Compute

At μ = 10³ the bound is about ρg + μ/4 ≈ 9,250 per bond, so 10⁴ · 4 · 9,250 ≈
3.7×10⁸ attempts per simulated year, about 9 s per year at 40 M/s; a 1,500 y
run is about 3.9 h. 11 φN × 2 starts × 3 seeds = 66 runs ≈ 255 core-hours.
At μ = 3×10² it drops to about 77 core-hours (run this first and use μ = 10³
only at the three check points, about 35 core-hours). This is the most
expensive model in the plan.

---

## Paper 2. Spatial Moran model and the biased voter model

**Citation (verified, PMC4947874 page).** R. Durrett, J. Foo, K. Leder
(2016). "Spatial Moran models, II: cancer initiation in spatially structured
tissue." *Journal of Mathematical Biology* 72(5): 1369–1400.
doi:10.1007/s00285-015-0912-1. PMC author manuscript. The PMC header gives
"2015 Jul 1" (online date) and volume 72(5); the 2016 print year is inferred
from volume 72 and is UNVERIFIED.

### Model

* Lattice ℤᵈ, simulated on "(ℤ mod L)ᵈ and N = Lᵈ sites", one cell per site.
  d = 2 is the case to use.
* Types 0, 1, 2; type i has fitness (1+s)ⁱ. Each cell "reproduces at rate
  equal to its fitness" and replaces one of its 2d nearest neighbours at
  random with its offspring (Sect. 1, paraphrased).
* Mutation i → i+1 at rate u_{i+1}; u_i = 0 for i ≥ 2.
* Continuous time, exponential clocks (rates throughout; the words
  synchronous/asynchronous do not appear).
* Two-type case: "This process is also known as the biased voter model
  (BVM)", with rates 1 and λ = 1 + s (Sect. 2).
* Parameters in the applications: s = 0.01, N = 10^5.5, u₁ = 8×10⁻⁸,
  u₂ = 4.5×10⁻⁴ or 8×10⁻⁶ (figure legends).

### Mapping to rdc

Fits exactly on `world(vn)`, k = 4.

```prolog
% models/pa/bvm.pl
world(vn).
cell(t0). cell(t1). cell(t2).
s(0.01). u1(0.0). u2(0.0).             % mutation off for the closure test
fit(t0, 1.0).
fit(t1, F) :- s(S), F is 1 + S.
fit(t2, F) :- s(S), F is (1 + S) ** 2.
r(A, B, A, A, R) :- fit(A, F), cell(B), B \== A, R is F / 4.   % birth onto a random neighbour
r(t0, Y, t1, Y, R) :- cell(Y), u1(U), R is U / 4.
r(t1, Y, t2, Y, R) :- cell(Y), u2(U), R is U / 4.
init(t0, 1). init(t1, 1).               % 50:50 random start for the closure test
```

Nothing needs flagging for fit. Two limits: the paper's target quantities
(waiting times σ₁, σ₂ with u ~ 10⁻⁸ and N ~ 10^5.5) are rare-event statistics
on large lattices that the closures do not address, and the shape-theorem
speed is a front property that the homogeneous pair approximation does not
predict.

### What the paper reports that can be reproduced

* Survival of a single type-1 mutant: the cluster size is a time change of a
  biased random walk, so survival probability is s/(1+s) (Sect. 2). This is a
  lattice-independent exact value: a runtime check, not a closure test.
* Front speed in d = 2: "The smallest value they considered was s = 0.025 for
  which they found the speed to be 0.0715 ± 0.0043" (quoting earlier
  simulations, Foo et al.), against 0.0729 from Theorem 1; and c₂ = 0.04129
  at s = 0.01 (Sect. 3 condition checks). The formula of Theorem 1 is an image
  missing from the fetched text; both printed values are consistent with
  c₂(s) ≈ √(πs / (4 log(1/s))), which is a reconstruction and UNVERIFIED.
* Fig. 4: population size of a growing clone against π(c₂t)² at s = 0.01; the
  simulated clone lags at short times and ends near 40,000 cells.
* Figs. 1–3: complementary CDFs of N u₁ s σ₁ and σ₂ against e^{−t} and the
  Theorem 4 form (1000, 1000 and 200 replications). Reproducible but expensive
  and not a closure test.

### Comparison to run

Three experiments, cheapest first.

1. **Relaxation from a random mixture (the closure test).** u₁ = u₂ = 0,
   types t0/t1 only. s ∈ {0, 0.01, 0.05, 0.2, 1.0}; p₁(0) ∈ {0.5, 0.05}.
   L = 256, run until p₁ > 0.99 or t = 2,000/s (t = 2,000 for s = 0), sample
   every 1 time unit, 8 replicates. Observables: p₁(t), the interface density
   ρ₀₁ (fraction of bonds that join unlike types), g₁₁ = P[1,1]/p₁².
   Predictions: mean field dp₁/dt = s p₁(1−p₁); pair approximation from
   `meanfield.py --pair` (its trajectory is the PA prediction; save the full
   trajectory rather than only the second half).
   Mean field is exact for the shuffled control. On the lattice the growth
   rate is s ρ₀₁/2 per site rather than s p₁(1−p₁), so the error of each
   closure is the error in ρ₀₁.
   Expected failure: at s = 0 (the voter model) the means are martingales and
   the interface density coarsens without limit in two dimensions; the pair
   closure with k = 4 predicts a nonzero stationary interface density. This is
   standard background (not from these five papers); verify before citing.
   spec E.1 already checks the noisy voter model, so the s = 0 runs connect to
   an existing exact test.
2. **Survival probability.** One t1 in a sea of t0, L = 128, s ∈ {0.05, 0.2},
   10⁴ seeds each, stop at extinction or |ξ| = 500. Compare with s/(1+s).
3. **Front speed.** A disk of radius 5 of t1 (so survival is near certain),
   L = 1024, s ∈ {0.025, 0.05, 0.1}, 10 replicates, radius along the axes
   against t; compare with 0.0715 ± 0.0043 and 0.0729 at s = 0.025.

### Compute

Rates are at most (1+s)/4 per bond. Experiment 1: 65,536 · 4 · 0.3 ≈ 8×10⁴
attempts per time unit; s = 0.01 to fixation needs t ≈ 10³ to 10⁴, so ≤ 10⁹
attempts (25 s); the whole grid of 5 × 2 × 8 = 80 runs is under 1 core-hour.
Experiment 2: most runs die in a few steps; under 0.5 core-hour. Experiment 3:
L = 1024 is 4.2×10⁶ cells, about 1.3×10⁶ attempts per time unit; radius 200
at speed 0.07 needs t ≈ 3,000, 4×10⁹ attempts, 100 s per run, 30 runs ≈ 1
core-hour.

---

## Paper 3. Contact process and niche construction in an ephemeral landscape

**Citation of the requested preprint (verified, api.biorxiv.org).**
M. T. Wetherington and J. E. Keymer (2018, posted 9 December 2018).
"Expansion, Exploitation and Extinction: Niche Construction in Ephemeral
Landscapes." bioRxiv, doi:10.1101/489096, version 1. Abstract (verified):
"we find a divergence in the qualitative behavior at the extinction threshold
between analytic (mean field) and numerical (IPS) results when niche
construction is confined to a small area in the spatial model."

**Source of model details.** The preprint body could not be fetched. The
bioRxiv API lists the published version as doi:10.1038/s41598-020-66888-9:
Miles T. Wetherington and Juan E. Keymer (2020), "Expansion, Exploitation and
Extinction: Niche Construction in Ephemeral Landscapes," *Scientific Reports*
10: 10067 (PMC7308365, CC BY 4.0). Everything below is from the 2020 article;
whether v1 has the same parameters is UNVERIFIED.

### Model

* Lattice: "a 2D lattice consisting of 256 by 256 sites with periodic boundary
  conditions".
* Time: populations "go extinct (at rate δ) and recruit adjacent habitable
  patches (at rate 1) stochastically and in continuous time", with
  exponential waiting times stated explicitly.
* Contact process: "if r*=1, each patch has four neighbors (North, East, South
  and West)", and a vacant site picks a neighbour at random. Colonization rate
  is 1/Z* per occupied neighbour.
* Ephemeral landscape: third state destroyed (−1). "All patches, regardless of
  state, are destroyed at rate e".
* Niche constructor (NC) reactions (Fig. 1): 1→∅ at δ; 1→−1 at e;
  (−1)ₓ + 1ᵧ → ∅ₓ + 1ᵧ at c/Z; ∅ₓ + 1ᵧ → 1ₓ + 1ᵧ at (1−c)α/Z*.
  Mean field (Eqs. 4–5): ṗ₋ = e(1−p₋) − c p₊p₋;
  ṗ₊ = (1−c)α p₊(1−p₊−p₋) − p₊(δ+e).
* Neighbourhoods: "We use a von Neumann neighborhood for colonization and
  construction." Colonization is fixed at ‖Z*‖ = 4; construction range r gives
  ‖Z‖ = 2r(r+1) (Eq. 9), a diamond of radius r.
* Second strategy (exploiter): the plain contact process (c = 0) competing for
  vacant sites, with "no competitive hierarchy".
* Parameters: δ = 0.1, α = 1 for the (c, e) maps; r ∈ {1, 4, 7} in Fig. 7,
  r up to 10 in Fig. 5.

### Mapping to rdc

**r = 1 fits exactly** on `world(vn)`:

```prolog
% models/pa/nc.pl   (r = 1, k = 4)
world(vn).
cell(occ). cell(vac). cell(dest).
delta(0.1). e(0.02). c(0.4). alpha(1.0).
r(occ, Y, vac, Y, R)  :- cell(Y), delta(D), R is D / 4.             % extinction
r(X, Y, dest, Y, R)   :- cell(X), X \== dest, cell(Y), e(E), R is E / 4. % destruction (occ and vac)
r(occ, dest, occ, vac, R) :- c(C), R is C / 4.                     % construction
r(occ, vac, occ, occ, R)  :- c(C), alpha(A), R is (1 - C) * A / 4. % colonization
init(occ, 1).                                                      % "completely occupied" start
```

The plain contact process is the same file with c = 0, e = 0 and colonization
rate 1/4 per bond.

The exploiter variant adds `cell(expl)` with `r(expl, vac, expl, expl, A/4)`,
extinction and destruction as for occ, and no construction.

**r > 1 fits with a custom world and `dir/3`.** Construction acts on the
diamond of radius r (k = 2r(r+1): 12, 40, 112, 220 for r = 2, 4, 7, 10);
colonization only on the 4 nearest. Make a world `worlds/diamond_R.pl` whose
`neighbours/1` lists all offsets with |dx| + |dy| ≤ r and exports
`is_nearest/1`. Write colonization with the vacant cell as initiator and give
vacant cells weight only on the nearest four directions:

```prolog
dir(vac, D, 1) :- is_nearest(D).
dir(vac, D, 0) :- direction(D), \+ is_nearest(D).
r(vac, occ, occ, occ, R) :- c(C), alpha(A), num_dirs(K), R is (1 - C) * A / K.
% hazard per nearest bond = R * K * (1/4) = (1-C) A / 4, as required
r(occ, dest, occ, vac, R) :- c(C), num_dirs(K), R is C / K.        % over the whole diamond
```

Vacant cells' one-cell events (destruction) are unaffected by the weights,
since the hazard summed over directions is still rate · k. Flags: the
pair closure assumes one neighbour set, and `rdmf.pl` classes the pair
approximation as approximate under `dir/3`; the closure for two nested
neighbourhoods is not the standard one, so for r > 1 compare simulation
against mean field and treat the PA column as indicative. The paper's
‖Z‖ = ℒ case (global construction) is long-range and does not fit; it is the
mean-field limit and needs no simulation.

### What the paper reports that can be reproduced

* Contact process thresholds for r* = 1: mean field δc = 1 against the
  lattice "δc≈0.6065". The standard pair closure gives a critical birth rate
  of k/(k−1) = 4/3 for k = 4, so δc = 0.75 (a derivation, to be confirmed by
  `meanfield.py --pair`).
* Contact-process order-parameter exponent from Fig. 4: "≈0.6116".
* NC model, δ = 0.1, α = 1 (Fig. 2): mean field "overestimates the region of
  parameter space where the metapopulation can persist"; the most robust
  strategy is "around c** = 0.4 for both IPS and MFA". The paper's (c, e) grid
  is 100 × 100, 5,000 time steps with the mean of the following 250.
* Transition type: mean field has a discontinuous jump to extinction at
  e(c)crit; the lattice with r = 1 has "a continuous phase transition, much
  like the one documented for the contact process" (Fig. 2 right,
  {α, δ, c} = {1, 0, 0.4}). With larger r the transition steepens, "eventually
  displaying a discontinuity, as shown for r=10" (Fig. 5 right).
* Snapshot near threshold: {α, δ, c, e} = {1, 0.1, 0.25, 0.045} (Fig. 3).
* Two-strategy phase map: Fig. 7, r = 1, 4, 7, {α, δ} = {1, 0.1}; four
  regimes described in the text; no numbers for the boundaries (UNVERIFIED
  beyond the figure).

The fetched text gives no numeric e_crit for the NC model; the mean-field
value follows from Eqs. 4–5 and the lattice value has to be measured.

### Comparison to run

1. **Contact process.** δ ∈ [0.50, 1.00] in steps of 0.025, finer
   (0.005) on [0.58, 0.78]. L ∈ {64, 128, 256}. Start fully occupied. Run
   T = 2×10³ (2×10⁴ within 0.03 of δc), burn-in T/2. 4 replicates.
   Observables: ⟨p₊⟩ (quasi-stationary: average over surviving replicates, and
   record extinction times), g₊₊ = P[+,+]/p₊², the conditional q(+|+).
   Predictions: mean field (1 − δ), pair approximation.
   Expected failure: the closure puts the threshold at 0.75, between mean
   field and the lattice, and gives a linear onset where the lattice has the
   directed-percolation exponent; the gap is largest near δc.
2. **NC, r = 1.** (c, e) grid 21 × 21 over c ∈ [0, 1], e ∈ [0, 0.1] (check the
   e axis range against Fig. 2, which was not read numerically), δ = 0.1,
   α = 1, L = 256, T = 5,000, average over the last 250 (as the paper) and over
   [2,500, 5,000]. 2 replicates, then 4 replicates on a refined band around
   the lattice e(c) curve. Observables: p₊, p₋, p∅, g₊₊, g₋₋, g₊₋, extinction
   indicator. Predictions: mean-field fixed points (all of them, since mean
   field is bistable at the discontinuity) and the pair approximation started
   from the fully occupied state.
   Plus the order-parameter cut at {α, δ, c} = {1, 0, 0.4} against e, L ∈
   {128, 256, 512}, to show the continuous transition and to locate where the
   pair approximation sits (continuous or discontinuous).
3. **NC, r ∈ {2, 4, 10}.** Same cut at {1, 0, 0.4}, L = 256.
4. **Exploiter.** One (c, e) cut at r = 1 and r = 4 through the regimes of
   Fig. 7. Lowest priority.

### Compute

All rates ≤ 1 per cell. Contact process at L = 256: 65,536 · 4 · 0.25 ≈ 6.6×10⁴
attempts per unit time (M is the per-bond bound); T = 2×10³ is 1.3×10⁸
attempts, 3 s. The δ grid (≈ 60 values × 3 sizes × 4 seeds, some 10× longer)
is about 2 core-hours. NC r = 1 grid: 441 × 2 runs of T = 5,000 at ≈ 10 s each
≈ 2.5 core-hours, plus the refinement band, about 5 core-hours total. r = 10
has k = 220, so each run is about 55× more attempts per unit time (the bound
scales with the sum over directions); 3 r values × 15 e values × 2 seeds at
L = 256 is roughly 10 core-hours.

---

## Paper 4. SIRS on a small-world lattice with temporary immunity

**Citation (verified, PMC page read in Chrome; Europe PMC record).** Anna
Litvak-Hinenzon and Lewi Stone (2009). "Spatio-temporal waves and targeted
vaccination in recurrent epidemic network models." *Journal of the Royal
Society Interface* 6(38): 749–760. doi:10.1098/rsif.2008.0343. PMID 18957362,
PMCID PMC2855507. (Published online 28 October 2008.)

### Model (Sect. 2, paraphrased, with short quotes)

* Square lattice wrapped into a torus; each node is linked to its k nearest
  neighbours along each of the four axis directions, no diagonals, so
  K = 4k contacts, with k = 3 unless stated (K = 12).
* Small-world rewiring: with probability p each link is rewired to an
  arbitrary node ("short cuts").
* States S, I, R. A susceptible becomes infected with probability q per
  infectious contact per step (the infection probability with n infectious
  contacts is given by Eq. 2.1, an image not captured; the text describes
  independent per-contact transmission).
* Durations are fixed: infected individuals recover "after a fixed time
  period, τ I"; immunity lasts τR time steps.
* Updating: a "two-dimensional cellular automata (CA)" with time steps, that
  is, synchronous discrete time.
* Settings: (i) τI = 4, τR = 9, k = 3, p = 0.02, q = 0.2 on 200 × 200
  (Fig. 1); (ii) syphilis: τI = 1 step (half a year), τR uniform on
  {8, …, 16}, p = 0.065, q = 0.36, a fraction φ = 0.2 gaining no immunity,
  birth–death μ = 0.02 per year (Fig. 2).
* Reproduction number "R 0≈qKτ I".

### Mapping to rdc

Does not fit as stated, in three ways:

1. **Shortcuts (p > 0) are long-range links on an irregular graph.** rdc
   worlds are translation-invariant lattices, so random shortcuts cannot be
   expressed. Only the p = 0 lattice fits. The paper's main results
   (pacemakers, the limit-cycle range in p, synchronization extinction) all
   need p > 0 and cannot be reproduced.
2. **Synchronous updates.** rdc is asynchronous. Use continuous time.
   Optionally, `clock(_, Shape)` with large Shape makes per-cell attempts
   regular and gives some local synchrony (as in `models/excitable.pl`); the
   analyzer treats closures as approximate under non-exponential clocks.
3. **Fixed durations.** Replace each fixed duration by a chain of exponential
   stages (gamma-distributed duration with integer shape). τI = 4 becomes
   I1..I4 at rate 1 each (mean 4, coefficient of variation 0.5); τR = 9 becomes
   R1..R9. Sharper durations need more stages per step (shape 4m at rate m),
   at the cost of more states and a larger M.

Infection is per-contact independent, so it is per-bond additive: per-step
probability q becomes hazard β = −ln(1−q) per infectious contact per unit
time (0.2231 for q = 0.2, 0.4463 for q = 0.36).

The 12-neighbour neighbourhood is a custom world:

```prolog
% worlds/axial3.pl : 12 neighbours, 3 along each axis
neighbours([d(1,0), d(2,0), d(3,0), d(0,1), d(0,2), d(0,3),
            d(-1,0), d(-2,0), d(-3,0), d(0,-1), d(0,-2), d(0,-3)]).
boundary(periodic, periodic).
exports([]).
```

```prolog
% models/pa/sirs.pl   (setting (i) at p = 0)
world('worlds/axial3.pl').      % or --world=FILE, per the README
ni(4). nr(9). beta(0.2231).     % beta = -ln(1 - 0.2)
cell(s).
cell(i(J)) :- ni(N), between(1, N, J).
cell(rr(J)) :- nr(N), between(1, N, J).
k(12).
r(i(J), s, i(J), i(1), B) :- cell(i(J)), beta(B).                 % per infectious contact
r(i(J), Y, i(J1), Y, R) :- ni(N), between(1, N, J), J < N, J1 is J + 1, cell(Y), k(K), R is 1 / K.
r(i(N), Y, rr(1), Y, R) :- ni(N), cell(Y), k(K), R is 1 / K.
r(rr(J), Y, rr(J1), Y, R) :- nr(N), between(1, N, J), J < N, J1 is J + 1, cell(Y), k(K), R is 1 / K.
r(rr(N), Y, s, Y, R) :- nr(N), cell(Y), k(K), R is 1 / K.
init(s, 95). init(i(1), 5).
```

For setting (ii): one infectious stage of rate 1; on recovery, enter an
immune chain of length n chosen uniformly from 8..16 (nine outcomes, each at
per-cell rate (1−φ)/9; outcome S at φ); birth–death as a one-cell reset to S
at μ per step. Each outcome is a separate (C, D), so they are separate
channels as rdc requires.

Also run k = 4 (`vn`) and K = 8 (two per axis), since the paper uses K = 8 or
12 and the closure's accuracy depends on k. The axial neighbourhood contains
triangles (e.g. offsets (1,0) and (2,0) are neighbours of each other); the
pair closure ignores them, which is an extra source of error at K = 8 and 12.

### What the paper reports that can be reproduced

Only the p = 0 end of the bifurcation diagram (Fig. 3, syphilis parameters):
"for p=0, the disease goes to extinction" (Sect. 2.4). Mean-field style
quantities: R0 ≈ qKτI, 9.6 for setting (i) and 4.3 for setting (ii). The
difference-equation results (Sect. 3; v_e = 0.530, Hopf curves in Fig. 5) are
for a model with shortcuts and are not comparable. Fig. 1 and the pacemaker
results need p > 0.

### Comparison to run

* Settings (i) and (ii) at p = 0, on vn (k = 4), axial K = 8 and axial K = 12.
* Sweep β (equivalently q ∈ {0.05, 0.1, 0.15, 0.2, 0.3, 0.4}) at fixed stage
  counts, plus stage multiplicity m ∈ {1, 2, 4} at q = 0.2 to see how the
  duration distribution moves the result toward the synchronous CA.
* L = 200 (the paper's size) and L = 400 (persistence in excitable media is
  size dependent).
* Run T = 2,000 steps, burn-in 500, sample every 1 step, 6 replicates.
* Observables: prevalence I(t) mean and half-range, dominant period (from the
  autocorrelation of I(t)), extinction indicator and time, g_II and g_IR,
  spatial autocorrelation of I to show wave or spiral structure.
* Predictions: mean field (endemic point or oscillation), pair approximation
  trajectory (mean and half-range, as `meanfield.py` reports).
* Expected failure: a lattice SIRS with long immunity is an excitable medium;
  persistence on the lattice runs on travelling waves and spirals, which the
  homogeneous pair closure cannot represent. The closure may predict a stable
  endemic point where the lattice shows waves or extinction.

### Compute

Rates ≤ about 1 per cell plus β per bond: with K = 12 and β = 0.22,
M ≈ 0.3 per bond; 4×10⁴ · 12 · 0.3 ≈ 1.4×10⁵ attempts per step; T = 2,000 is
3×10⁸ attempts, about 8 s. The grid (2 settings × 3 neighbourhoods × 6 q ×
2 sizes × 6 seeds ≈ 430 runs, ×4 for L = 400) is about 3 core-hours.

---

## Paper 5. Metastable states and nucleation in the kinetic Ising model

**Citation (verified, APS abstract page).** K. Binder and H. Müller-Krumbhaar
(1974). "Investigation of metastable states and nucleation in the kinetic
Ising model." *Physical Review B* 9(5): 2328 (end page not shown; UNVERIFIED).
doi:10.1103/PhysRevB.9.2328. Published 1 March 1974.

Only the abstract was accessible. It describes the relaxation of a
two-dimensional Ising ferromagnet "after a sudden reversal of the applied
magnetic field", studied by Monte Carlo on finite square lattices (the sizes
are typeset as math and did not render: UNVERIFIED), with metastable states
ending at a "coercive field", and a cluster-dynamics theory that "contradicts
the mean-field theory and other extrapolations, predicting the existence of a
spinodal curve". Nothing else about the model, its dynamics, temperatures,
fields or results is verified from this paper.

**Secondary source for the definition.** P. A. Rikvold, H. Tomita,
S. Miyashita, S. W. Sides, "Metastable lifetimes in a kinetic Ising model:
Dependence on field and system size," arXiv:cond-mat/9401076 (preprint
FSU-SCRI-94-11; journal reference not shown on the fetched page, UNVERIFIED).
From ar5iv: Hamiltonian ℋ/k_BT = −K Σ⟨ij⟩ s_i s_j − H Σ s_i with s_i = ±1;
single-spin-flip dynamics with acceptance min[1, exp(−ΔE)]; sequential updates
for most runs and random-site updates for comparison at L = 128 and 720; time
in Monte Carlo steps per spin; T = 0.8 Tc (K = 0.550858); L = 64 to 720,
periodic; mean lifetime as first passage to m = 0.7, 100 realizations per
point; mean-field spinodal H_MFSP(0.8 Tc) ≈ 0.33. This source also cites
Müller-Krumbhaar and Binder, J. Stat. Phys. 8, 1 (1973) for the dynamics (not
fetched, UNVERIFIED). Whether the 1974 paper used the same acceptance rule,
update order and temperatures is UNVERIFIED.

### Model as used for the plan

Square lattice, k = 4, spins ±1, nearest-neighbour coupling K and field H,
single-spin-flip dynamics. In continuous time the flip rate of spin i is a
function of the local field K Σ_j s_j + H, for example the heat-bath rate
w = ½[1 − s_i tanh(K Σ_j s_j + H)] or the acceptance rule above. Protocol:
equilibrate at H > 0, reverse to H < 0, record m(t) and the first-passage time
to m = 0.7.

### Mapping to rdc

**Does not fit.** The flip rate depends nonlinearly on the sum over all four
neighbours. A per-bond additive rate gives a flip rate linear in the number
of unlike neighbours; with k = 4 a linear rate cannot satisfy detailed
balance against exp(−ΔE) for all five neighbour configurations, and the
linear (noisy voter) dynamics has no ordering transition. Expanding the cell
state to carry a neighbour count does not work either, because a flip would
have to update four neighbours' counters at once and an rdc event changes two
cells.

**Closest encoding: a fast sequential probe** using `dir/3`. A cell that
attempts a flip enters a probe state that reads its four neighbours one at a
time, then flips with the probability for the accumulated sum:

```prolog
% models/pa/ising_probe.pl   (world(vn); approximate)
world(vn).
kk(0.550858). hh(-0.1). fast(50.0).
cell(sp(S)) :- member(S, [-1, 1]).
cell(pr(S, D, Acc)) :- member(S, [-1, 1]), between(0, 3, D), between(-4, 4, Acc).
cell(done(S, Acc))  :- member(S, [-1, 1]), between(-4, 4, Acc).
spin(sp(S), S). spin(pr(S, _, _), S). spin(done(S, _), S).
dir(pr(_, D, _), D, 1).                       % a probing cell looks only in direction D
dir(pr(_, D, _), E, 0) :- direction(E), E \== D.
r(sp(S), Y, pr(S, 0, 0), Y, 0.25) :- cell(Y).            % attempt: per-cell rate 1
r(pr(S, D, A), B, Next, B, F) :- fast(F), cell(B), spin(B, SB), A1 is A + SB,
    ( D < 3 -> D1 is D + 1, Next = pr(S, D1, A1) ; Next = done(S, A1) ).
r(done(S, A), Y, sp(S1), Y, R) :- cell(Y), fast(F), kk(K), hh(H),
    S1 is -S, W is 0.5 * (1 - S * tanh(K * A + H)), R is F * W / 4.
r(done(S, A), Y, sp(S), Y, R) :- cell(Y), fast(F), kk(K), hh(H),
    W is 0.5 * (1 + S * tanh(K * A + H)), R is F * W / 4.
```

(Draft: the `between(-4,4,Acc)` range includes impossible parities and the
arithmetic needs checking against rdc's allowed builtins; `tanh` is not in the
README's list of rate functions, so precompute the five weights as facts.)

This is exact only as `fast` → ∞: neighbours can flip during a probe, the
probe reads them at slightly different times, and the attempt-to-flip delay is
a sum of exponentials. The error is of order 1/fast per attempt. Cost scales
with `fast` through the global bound M. The pair closure in `meanfield.py`
does not apply to this encoding in any useful sense (the probe states are
artefacts). The alternative is to treat this model outside rdc: a 50-line
reference simulator in the harness for the true dynamics, plus a dynamic pair
closure for count-dependent rates (the other k−1 neighbours of a cell drawn
from q(x|s), which makes the flip rate an expectation over a binomial). That
closure is a small extension of `meanfield.py`, separate from this evaluation.

### What can be compared

From the abstract: the existence of a fairly sharp coercive field without a
susceptibility singularity, and the contrast with a mean-field spinodal. From
the secondary source: T = 0.8 Tc, H_MFSP ≈ 0.33, the lifetime cutoff m = 0.7,
L = 64 to 720. Equilibrium checks that need no paper: critical coupling of the
exact square-lattice solution K_c = ½ ln(1+√2) = 0.4407, pair closure on k = 4
K_c = ½ ln(k/(k−2)) = 0.3466, mean field K_c = 1/k = 0.25 (standard results,
not from these sources).

### Comparison to run

1. Reference simulator against the rdc probe encoding at fast ∈ {10, 50, 200},
   L = 64, K = 0.550858, H ∈ {−0.1, −0.2, −0.3}: mean lifetime and m(t).
   50 replicates. This measures the encoding error.
2. Equilibrium m(K) at H = 0, L = 128, K ∈ [0.30, 0.60], against the three
   critical couplings, 4 replicates, with the reference simulator.
3. Field reversal at K = 0.550858, |H| ∈ [0.05, 0.5], L ∈ {64, 128, 256}:
   lifetimes, the field below which m(t) shows a plateau, against the mean-field
   spinodal (0.33) and the pair closure's spinodal.

### Compute

Reference simulator: trivial (minutes). rdc probe at fast = 50: bound M ≈ 50
per bond, 16,384 · 4 · 50 ≈ 3.3×10⁶ attempts per unit time at L = 128;
lifetimes of 10²–10³ MCSS give 10⁹–10¹⁰ attempts per run, 30–300 s. The
probe-error study (3 × 3 × 50 runs at L = 64) is about 3 core-hours.

---

## Cross-cutting

### Harness

One driver, one results file, one figure per model, one make target.

* `models/pa/*.pl`: the models above, each with its parameters as facts
  (`rate/2`, `phiN/1`, ...) so a sweep rewrites one fact. Two worlds:
  `worlds/axial3.pl` (and a K = 8 sibling) and a generated `worlds/diamond_R.pl`.
* `tests/pa_eval/specs.json`: per model, the model file, world, parameter
  grid, lattice sizes, T, burn-in, sampling interval, replicates, initial
  conditions (list of `init/2` sets), and observables.
* `tests/pa_eval/run.mjs`: generalizes `tests/foodweb_run.mjs`. For each grid
  point: write the parameter facts to a temporary model, compile with
  `rdc.pl`, export with `rdmf.pl`, run `meanfield.py --pair --json` from each
  initial condition, run the lattice and the shuffled control (the control
  checks rates and time units end to end against mean field, as in the food
  web, where it matched to 0.002). Record singleton densities, the full pair
  matrix P[A,B] from both axis orientations, g_AB = P[A,B]/(p_A p_B), and
  the time series. Extinction is detected and recorded with its time.
  Replicates run in parallel with `worker_threads`, one per core.
* Output: `out/pa_eval/results.json`, keyed by model and grid point, with the
  git commit of the repository, the hash of `meanfield.py`, lattice and closure numbers side by side, and the
  number of replicates that went extinct.
* `tools/pa_plot.py`: one figure per model (`out/pa_eval/<model>.png`):
  lattice mean ± replicate range, mean field, pair approximation and the
  paper's reference values against the swept parameter; a second panel with
  g_AA.
* Makefile: `pa-eval` runs everything; `pa-eval-quick` runs each model at one
  small grid (L = 64, short T, 1 replicate) in a few minutes, which is also
  the regression test for the harness.

Analyzer requirements: fixed-point search for the
pair approximation from several starts (bistable models), a stiff integrator
option, the full trajectory in the JSON, and (optionally) count-dependent
rates for the Ising model.

### Order

1. **Contact process and NC at r = 1 (paper 3).** Cheapest (about 7
   core-hours), exact fit, three sharp numbers (1, 0.75, 0.6065), and a
   documented change of transition type. Builds the extinction and
   quasi-stationary handling the others need.
2. **Biased voter model (paper 2).** About 2.5 core-hours, exact fit, known
   exact anchors (survival s/(1+s), voter-model means), and a transient rather
   than stationary test of the closure.
3. **Lattice SIRS at p = 0 (paper 4).** About 3 core-hours. Approximate fit
   (continuous time, stage chains, no shortcuts); tests the closure on
   oscillatory and excitable dynamics.
4. **NC at r > 1 (paper 3).** About 10 core-hours; needs the diamond world and
   `dir/3`; shows the closure as k grows.
5. **FGBA (paper 1).** Exact fit but stiff: 80–250 core-hours depending on the
   rescaling, plus the rescaling check. The closure is expected to fail for a
   reason the paper names (finite-size fire extinction).
6. **Kinetic Ising (paper 5).** Does not fit; only through the probe encoding
   and a reference simulator; the closure needs an analyzer extension. Last.

Total: roughly 110–280 core-hours, dominated by FGBA.

### Risks

* **Stiffness and the global bound.** FGBA spans ten orders of magnitude; the
  rescaling of the fast block changes the model, and its effect must be
  measured, not assumed.
* **Absorbing states near thresholds.** Contact process, NC and SIRS all have
  an absorbing state; finite lattices go extinct near criticality, and
  averages must be quasi-stationary (over survivors, or with
  reinjection) and reported with the extinction count.
* **Bistability in the closures.** The pair approximation integrated from one
  initial condition finds one attractor. FGBA and NC need several starts and
  a fixed-point search.
* **Analyzer drift.** record the hash of `meanfield.py` with every result and re-run the quick target after each change.
* **Factor-of-k errors.** Per-bond against per-cell rates (and 1/Z factors in
  paper 3) are easy to get wrong; the shuffled control against mean field
  catches them, so every model runs it at one grid point.
* **Model mismatch.** Paper 4 is synchronous with fixed durations and
  shortcuts, paper 5 has neighbour-count rates; results for those are for the
  closest rdc model, not the paper's model, and must be labelled so.
* **Unverified details.** bioRxiv v1 text (used the 2020 article), PNAS SI
  (Figs. S1–S3), the formula in Theorem 1 of paper 2, and everything in the
  body of paper 5. Numbers read from figures only are marked UNVERIFIED above.
* **Neighbourhoods with triangles** (axial K = 8, 12; diamond r > 1) add
  closure error beyond the usual pair approximation, which confounds the
  comparison with k = 4.
