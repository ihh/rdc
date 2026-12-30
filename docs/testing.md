# Verification

What the test suite checks, and against what. How to run it is in
[CLAUDE.md](../CLAUDE.md).

* `tests/test_compiler.pl` (59 tests). The IR is checked against the reference
  generator on every ordered pair for `rps`, `decay`, `cavern_tiny` and the
  semantic test models, and on random pairs for `cavern_large` (whose
  reference uses the original, un-unfolded clauses). Other tests cover set
  semantics within a clause versus addition across clauses, refused and
  accepted unfoldings, tabled left recursion in a guard, stratified negation,
  copy demotion, bound validity and exactness, an encode/decode round trip, and
  type inference without enumerating 263,680 states, and distinct rates
  within a clause adding (each distinct answer of a clause is an event).
  Eleven rejection tests each name the failed obligation: unbound output,
  illegal output state, negative rate, infinite `cell/1`, directive, impure
  builtin, unstratified negation, table over budget, overlapping `cell/1`
  clauses, unconstrained cell variable, state wider than `--max-width`.
* `tests/test_wasm.mjs`. The compiled module's `enumerate` matches the reference
  generator on all 16,641 pairs of `cavern_tiny` and 3,000 random pairs of
  `cavern_large`. Every pair's total hazard is at most M, and sweeping `u`
  through `attempt` reproduces outcome probabilities `rate/M` to 2e-5.
* `tests/harvest.mjs` collects the ordered neighbor pairs that actually occur
  along simulations (several topologies, dense and sparse starts); the
  reference generator is computed for them in Prolog and the WASM module must
  match (247 pairs for `cavern_tiny`, 4,000 for `cavern_large`).
* `tests/fuzz.sh N SEED` (seeded through `lib/rd_seed.pl`, since SWI-Prolog
  9.0.4 gives one random stream for every seed below 2^32) generates random models mixing atomic, product and
  correlated (joint) alternatives with rule templates that exercise copies,
  keys, demotion, repeated variables, computed rates, accepted and refused
  unfolding, negation and recursion; each is compiled with an exhaustive IR
  check and an exhaustive WASM check. 200 distinct models (seeds 1 to 4), 0
  failures. (The earlier count of 360 models was one set of 50 tested repeatedly;
  see the seeding note above.)
* `tests/test_rng.mjs`. Bond selection: chi-square tests of visits per site,
  row and column, and arrivals per site (which tests directions), on
  non-square, non-power-of-two grids in all three topologies.
* `make perf` / `tests/perf.mjs` fails if any attempt exceeds the certificate.
* `tests/test_dir.mjs`. Biased walkers (`models/test/walker.pl`: 3 on the
  east bond, 1 on the others, by `r/6`) drift at the predicted velocity
  `sum_k rate_k * dx_k` on all three topologies. `tests/test_r6.mjs`: on each
  of the four kernels, walkers that crawl only toward their heading
  (`models/test/heading.pl`) stay on their line, with Poisson displacement of
  mean 2t along it; `make test` also checks its tables against the
  reference in every direction (`--check`, `test_wasm.mjs`).
* World tests (`tests/test_compiler.pl`): the side and compass vocabularies
  evaluate to the right facts; calling an unexported world predicate,
  redefining one, or declaring a world that conflicts with `--world` is
  rejected; `species/2` desugars correctly; `r/6` gives each direction its
  rates (sand), and `dir/3` is rejected.
* `tests/test_geometry.mjs`. On each topology, a pointer acting forward, in
  the opposite direction, or one step clockwise marks exactly the neighbor
  the built-ins say it should, for every heading.
* `tests/test_clock.mjs`. `ln` against `Math.log` over 200,000 arguments;
  gamma samples with shapes 0.5, 1, 3 and 25 against the gamma mean, variance
  and skewness; per-state clock classes against the reference; shape-1 clocks
  reproduce the Markov decay curve on all three topologies; shape-10 renewal
  counts have the theoretical mean and variance (variance 20.2 against 20.0;
  exponential clocks would give 200).
* `tests/test_derived.mjs`. Derived keys change only how a table is
  keyed: `models/test/derived_key.pl` compiled with and without them
  gives the same outcome list (C, D, rate) for every ordered pair of its
  289 states in each of the 4 directions (334,084), and the same direct
  kernel pair totals; `test_wasm.mjs` checks the derived build against
  the reference on 4,000 random pairs and `test_rates.mjs` its bounds on
  every kernel. `tests/test_compiler.pl` checks on
  `models/test/derived_edges.pl` which clauses are keyed on a sum (a
  comparison of two sums, a sum used beside a raw field) and which keep
  raw keys (a sum that is an output, a lookup that fails for a value),
  each against the reference on every pair.
* `tests/test_rates.mjs`. Every kernel fires each outcome at its table's
  rate. For states drawn at random and from short runs, and every
  direction (with r/6, the direction bits of b), each pair's row total in
  the uniformized kernel's tables (`enumerate`, which `test_wasm.mjs`
  checks against the reference) must be at most M, at most the bound the
  clocked and sum kernels thin the source's attempts against in that
  direction (a lower bound would cap the pair's rate), and equal to the
  direct kernel's `pair_total`. `make test` runs it on models with merged
  units and directional rules, Pipeline among them; with the second
  round's direction bug restored it fails on `models/test/dir_merged.pl`.
* The fuzzer picks a topology per model and adds random `r/6` clauses (fixed
  directions, directions from the state, computed rates, the direction
  built-ins) and `clock/2,3` clauses, checked against the reference in every
  direction.
* `tests/test_sim.mjs`. Time calibration: on all three topologies, the
  surviving fraction of a decaying species matches `exp(-0.3 k t)` within one
  standard deviation on a 128² grid. The same seed gives the same trajectory
  hash and a different seed gives a different one. A grid of illegal codes runs without a trap.
