# rdc: a Prolog-to-WebAssembly compiler for stochastic lattice reactions

`rdc` compiles a pure Prolog description of a reaction-diffusion cellular
automaton (legal cell states in `cell/1`, local reactions in `r/5`) into a
self-contained WebAssembly module that simulates the continuous-time jump
process exactly, by uniformization. It implements the factored, A-specialized,
resource-certified pipeline proposed in `../local_worlds_research_report_updated.md`
(sections 1 and 2), up to and including WASM code generation. The compiler is
written in SWI-Prolog and emits the WASM binary itself, so it needs no external
toolchain. The earlier ChatGPT prototype is kept in `v0/` (see "Review of v0" below).

```
make test     # compile the models; Prolog tests, WASM differential, RNG, simulation and certificate checks
make perf     # worst case vs measured instructions per attempt along trajectories
make viewer   # build viewer/models; then serve the directory and open viewer/
make fuzz     # 50 random models, each checked exhaustively
make bench    # attempted updates per second on a 256x256 grid
swipl rdc.pl -- models/cavern_large.pl out/cavern_large --summary --check
```

Requires SWI-Prolog (tested with 9.0.4) and Node.js (tested with 24).

## Results on the bundled models

| Model | Legal states | Ordered state pairs | Residual cases | Units after merging | Table bytes | Compile time | Worst case (instrs/attempt) | Throughput |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `rps.pl` (rock-paper-scissors) | 4 | 16 | 5 | 2 | 2,704 | 0.2 s | 342 | 40 M attempts/s |
| `cavern_tiny.pl` | 129 | 16,641 | 13 | 4 | 101,840 | 0.3 s | 422 | 51 M attempts/s |
| `cavern_large.pl` | 263,680 | 6.95 × 10^10 | 21 | 10 | 781,744 | 1.1 s | 502 | 41 M attempts/s |

Without unfolding, `cavern_large` needs 1,048,717 table entries and 131 s to
compile; unfolding brings that to 909 entries in 0.6 s before merging.
Merging then spends memory (909 entries become 19,008, in units of at most
4,096) to cut the worst case. Each attempt's worst case is the rule part (159, 239 and 319
instructions) plus a fixed 183 for bond choice, two RNG draws and the update.

Throughput was measured with Node 24 on an Intel Xeon W-3223 (3.5 GHz), one
thread, 256 × 256 von Neumann grid, random legal initial states: 41 M
attempts/s on the large model is 621 sweeps/s at 256², or about 1,600 sweeps/s
at 160². Measured along trajectories (`make perf`), `cavern_large` averages
300 to 320 instructions per attempt against its certificate of 502; the most
expensive attempt observed used 435.

The cavern models put a geology field, an occupant (none, or a person with
tribe, profession and energy) and signal channels in each cell. In
`cavern_large`, movement is compiled to a 32-entry table indexed by energy
alone: tribe, profession, the signal channels and the destination's geology are
copied bit-for-bit and never enumerated.

## The language

A model is an ordinary Prolog file. Nothing in it is executed until every
clause has been checked; directives are rejected.

* `cell(T)` defines the finite set of legal cell states (ground terms of any shape).
* `r(A, B, C, D, Rate) :- Body.` is a reaction: an ordered neighbour pair in
  states `(A,B)` changes atomically to `(C,D)` with hazard `Rate`. `Rate` may be
  a number, an arithmetic expression over body variables, or an atom `N`
  looked up as `rate(N, R)`.
* `color(Cell, Color)` (optional) gives the viewer's colour for a state:
  `'#rrggbb'` or `rgb(R,G,B)`, first matching clause wins. It is compiled like
  a one-cell rule, tabulated over only the fields its body reads.
* `init(Cell, Weight)` (optional, finite and ground) weights random initial states.
* Any other predicates are helpers. They may be recursive (every user predicate
  is tabled, so left recursion over finite domains terminates) and may use
  stratified negation `\+ G` on ground goals.
* Allowed builtins: control (`,` `;` `->` `\+`), unification and term
  comparison, `is` and arithmetic comparison, `between/3`, `succ/2`, `plus/3`,
  `member/2`, `memberchk/2`, `nth0/3`, `nth1/3`, `sum_list/2`, `max_list/2`,
  `min_list/2`, type tests, `functor/3`, `arg/3`, `=../2`. Anything else (assert,
  I/O, cut) is rejected.

### Stochastic semantics

For an ordered pair `(A,B)`:

    Q[(A,B) -> (C,D)] = sum over reaction clauses k of rate_k(A,B,C,D)

Within one clause the answers `{(C,D,Rate)}` of the body form a set: several
proofs of the same outcome are one event channel, not several. Separate clauses
add. A clause that gives one `(C,D)` two different rates is rejected. Identity
outcomes are null events. Every oriented bond is a proposal site, so a rule that
ignores `B` (for example `r(A, B, empty, B, 0.02)`) fires at 0.02 per bond, and a
site of degree k loses its occupant at 0.02k.

`lib/rd_ref.pl` implements this semantics directly by grounding. It is the
oracle every other layer is tested against, and is never used by the compiler.

## How it compiles

```
model.pl --rd_load--> sandboxed tabled module + clause data
         --rd_type--> factored cell type with a bit layout
         --rd_unfold--> reaction clauses with helpers unfolded where it pays
         --rd_analyze--> residual cases: tests, key fields, copies, tables, bound M
         --rd_codegen + rd_wasm--> model.wasm + model.json (metadata, certificate)
```

**Cell type inference** (`lib/rd_type.pl`). Goals in a `cell/1` clause body
that share no variables are independent, so the clause denotes a product and is
never enumerated. Each component is enumerated on its own, grouped by principal
functor, and split into the finest product partition of argument positions.
Constant fields fold into the skeleton and single-alternative sub-types are
inlined. The result is a tagged union of products with a bit layout.
Alternatives from different `cell/1` clauses must be disjoint (checked) so the
encoding is injective. States wider than 64 bits are rejected.

**Specialization on A and B** (`lib/rd_analyze.pl`). Each reaction clause is
matched, by Prolog unification, against every alternative its input patterns
can select. Each match is a *case* with mask tests on the A and B codes. Every
input field the match reaches is classified:

* *key*: read by the body or rate, repeated, or not copyable. Its code is
  part of the table index.
* *copy*: appears once in the input, not in the body, and lands in C or D on a
  field of identical type. It costs a shift, a mask and an or, however large its domain.
* *drop*: never used again.

The case table is then filled by running the body in the tabled model for every
combination of key-field values: the product of key-field ranges, never
`|cells|²`. A copy candidate that turns out to land somewhere its bits cannot be
moved (a different type, or an alternative chosen by the outcome) is demoted to a
key and the case is re-tabulated.

**Unfolding** (`lib/rd_unfold.pl`). A clause that calls a helper on a whole
sub-term (say `diffuse(S1, S2, S1n, S2n)` on a three-channel signal) forces all
of that sub-term into the key. Unfolding the helper's clauses into the reaction
exposes their head unifications, and the untouched channels become copies. In
`cavern_large` this turns a 262,144-entry diffusion table per case into three
64-entry tables. Unfolding into several branches is exact only if no two
branches can produce the same `(C,D)` for the same `(A,B)` (set semantics
within a clause). The unfolder proves this for every pair of branches by
compiling their conjunction as a clause and requiring it to have no outcomes,
and refuses the unfolding otherwise (`models/test/overlapping_helper.pl` is a
case it must refuse). The choice is cost-driven: estimated table entries plus a
fixed overhead per case.

**Uniformization bound.** M must bound the total outgoing hazard of every
`(A,B)`. Cases whose tests pass together are pairwise compatible, so
`max over cases c, over top-level alternative pairs, of the sum of row maxima of cases compatible with c`
is a valid bound. It is exact for `rps`; for `cavern_tiny` it is 1.55 against
an exact 1.45 (it counts identity outcomes).

**Dispatch and merging** (`lib/rd_units.pl`). `attempt(a, b, u)` starts with
one `br_table` on the top-level tags of A and B, selecting the group of cases
compatible with that pair; tag tests the dispatch has established are dropped
from the cases. Within a group, cases are then merged greedily into *units*,
the inverse of unfolding: a merged unit's key is the union of the bit ranges
both cases read (their keys and remaining mask tests), so one lookup replaces
two sets of tests, keys and row skips. Each stored outcome carries the index
of its copy program, so cases that copy different fields can share a table.
Merging stops at 4,096 entries per unit (`--max-merge=N`, `--no-merge`).
Merged rows are computed from the units' own tables, so merging is exact by
construction (and checked by the differential tests). Because each unit row
is now one (A,B) class, `M_group = sum of unit row maxima` is a second valid
bound; the smaller of the two is used. It is exact for `rps` and `cavern_tiny`.

**Code generation** (`lib/rd_codegen.pl`, `lib/rd_wasm.pl`). Each unit is a
straight-line block: remaining mask tests, key extraction, a row-total skip
(`u >= total` means nothing in the row fires: subtract and move on), then a
scan of at most one row and, if a unit has several copy programs, a
`br_table` to the right one. `run(n)` uses two splitmix64 draws per attempt:
x and y from the two halves of the first by multiply-shift, the direction from
the low half of the second and `u = M (r >> 11) 2^-53` from its high bits (the
overlap moves outcome probabilities by under 2^-32 relative). Neighbour
coordinates wrap by compare-and-subtract, with no integer division. Von
Neumann, hexagonal (axial) and Moore neighbourhoods are runtime options.
Physical time is `attempts / (bonds × M)`. Keys are bounds-checked, so even
illegal state codes cannot read outside the tables.

**Certificate** (in `model.json`). The worst-case number of wasm instructions
executed by one attempt is computed by counting the emitted code: for the
costliest dispatch group, every unit's prefix plus one full row scan and the
costliest fire, plus the fixed per-attempt overhead of `run` (bond choice,
both RNG calls, the update). There is no runtime
recursion or allocation, and scratch memory is 16 bytes. Budgets on table size
per case, total table size and state width are enforced before any enumeration,
and an over-budget program is rejected with the clause, its key fields and their ranges.

## Monitoring worst-case and measured cost

`rdc --profile` builds an instrumented module: before every control
instruction it adds the number of original instructions executed since the
last checkpoint to a counter, and `run` records each attempt's total in a
4,096-bin histogram. The counts are exact for the uninstrumented code, so they
can be compared with the certificate directly. `make perf` runs each model
from three kinds of initial condition (uniform random legal states, a few
large clumps, one background state with 2% speckle) and reports, per time
window, the mean, p50, p99, p99.9 and maximum instructions per attempt, the
acceptance rate and the measured attempts/s of the plain build on the same
trajectory. It fails if any attempt exceeds the certificate.

The mean cannot be predicted reliably from the model alone. Which (A,B) pairs
are adjacent depends on clumping, so the cost distribution drifts as patterns
form: in `cavern_large` started from sparse speckle, p99 falls from 419 to 305
within eight time units as the system organizes. The viewer shows the same measurements live.

## Viewer

`viewer/index.html` loads compiled modules from `viewer/models/` (built by
`make viewer`) and runs them on the main thread with a per-frame time budget.
It colours cells with the model's `color/2`, initializes from `init/2` (or
uniform legal states, or clumps), paints with a brush (shift-click picks a
cell's state), decodes the state under the cursor, lists the commonest colours,
and with "measure" checked swaps in the profiling build and plots the live
instruction histogram against the certificate. Serve the directory over HTTP
(`python3 -m http.server`) to use it locally.

## Verification

* `tests/test_compiler.pl` (28 tests). The IR is checked against the reference
  generator on every ordered pair for `rps`, `decay`, `cavern_tiny` and the
  semantic test models, and on random pairs for `cavern_large` (whose
  reference uses the original, un-unfolded clauses). Other tests cover set
  semantics within a clause versus addition across clauses, refused and
  accepted unfoldings, tabled left recursion in a guard, stratified negation,
  copy demotion, bound validity and exactness, an encode/decode round trip, and
  type inference without enumerating 263,680 states. Twelve rejection tests
  each name the failed obligation: unbound output, illegal output state,
  nonfunctional rate, negative rate, infinite `cell/1`, directive, impure
  builtin, unstratified negation, table over budget, overlapping `cell/1`
  clauses, unconstrained cell variable, state wider than 64 bits.
* `tests/test_wasm.mjs`. The compiled module's `enumerate` matches the reference
  generator on all 16,641 pairs of `cavern_tiny` and 3,000 random pairs of
  `cavern_large`. Every pair's total hazard is at most M, and sweeping `u`
  through `attempt` reproduces outcome probabilities `rate/M` to 2e-5.
* `tests/harvest.mjs` collects the ordered neighbour pairs that actually occur
  along simulations (several topologies, dense and sparse starts); the
  reference generator is computed for them in Prolog and the WASM module must
  match (247 pairs for `cavern_tiny`, 4,000 for `cavern_large`).
* `tests/fuzz.sh N SEED` generates random models mixing atomic, product and
  correlated (joint) alternatives with rule templates that exercise copies,
  keys, demotion, repeated variables, computed rates, accepted and refused
  unfolding, negation and recursion; each is compiled with an exhaustive IR
  check and an exhaustive WASM check. 240 models (seeds 1 and 2), 0 failures.
* `tests/test_rng.mjs`. Bond selection: chi-square tests of visits per site,
  row and column, and arrivals per site (which tests directions), on
  non-square, non-power-of-two grids in all three topologies.
* `make perf` / `tests/perf.mjs` fails if any attempt exceeds the certificate.
* `tests/test_sim.mjs`. Time calibration: on all three topologies, the
  surviving fraction of a decaying species matches `exp(-0.3 k t)` within one
  standard deviation on a 128² grid. The same seed gives the same trajectory
  hash and a different seed gives a different one. A grid of illegal codes runs without a trap.

## Review of v0 (the ChatGPT prototype, now in `v0/`)

v0 parsed `r/5` clauses with `read_term/3`, compiled ground fact tables, and
evaluated guards with a JavaScript unifier over JSON terms. Run under SWI-Prolog
for the first time here, its compiler worked; two of its five Prolog tests
failed on test bugs (JSON atoms read back as strings, an exact float
comparison), now fixed. Its design problems:

1. **Rates multiplied by proofs.** A guard with an existential variable, e.g.
   `r(x,y,y,x,m) :- porous(_)` with two `porous` facts, fires at twice the
   rate, because each matching table row is a separate channel. This is the
   proof-versus-channel error the report warns about.
2. **No state space.** Without `cell/1`, outputs were never checked for
   legality and finiteness was never established. With no arithmetic, energy
   could not change.
3. **Loose bound.** The uniformization bound was the sum over all rules of
   `rate × max_answers`, including rules that can never fire on the same pair.
4. **Interpretive runtime.** Per-attempt JSON unification, `JSON.stringify`
   equality and allocation, no WASM, and a "worst-case steps" figure not tied to
   any executable code.
5. **No helpers.** Only ground facts and comparison guards: no recursion,
   negation or helper rules.

## Limitations and next steps

* **Fewer instructions per attempt.** About 183 of every attempt's
  instructions are fixed bond choice, RNG and update, and the per-unit
  prefixes (tests, key, skip) dominate the rest. Merging is greedy, with a
  flat size cap; a cost model that weighs table memory against measured
  frequencies (from the profiling build) could choose merges better.
* **Cache pressure.** Merged tables for `cavern_large` take 780 KB, which
  competes with the 512 KB grid for cache at 256². Throughput has not dropped,
  but larger models will need the memory/instruction trade to be measured.
* **Demand analysis.** A key field is currently tabulated in full whenever the
  body mentions it. A body that only inspects part of a term (its functor, say)
  could key on that part.
* **Unary reactions.** Single-site events are written as pair rules and fire per
  bond. A `u(A, C, Rate)` form with per-site hazard needs its own proposal
  stream in the kernel.
* **Tighter bound.** M counts identity outcomes and uses pairwise test
  compatibility; a tighter M means fewer null proposals.
* **Geological autonomy and other projection certificates** (report section 3)
  can be read off the per-case read/write field sets but are deferred.
* **Viewer.** Runs on the main thread; a worker with `OffscreenCanvas` would
  keep painting smooth at high speeds. Colours are per state, with no
  projection views (geology only, signals only) yet.
* **Ecology.** The cavern rates are illustrative. With the current ones the
  population fills the open cave; nothing here is calibrated.
* `models/cavern_tiny.pl` and `cavern_large.pl` embed `models/cavern_rules.inc`
  and `models/cavern_display.inc` textually, since models cannot load files.
