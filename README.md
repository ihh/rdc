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
make test     # compile the models, run 28 Prolog tests, WASM differential and simulation tests
make bench    # attempted updates per second on a 256x256 grid
swipl rdc.pl -- models/cavern_large.pl out/cavern_large --summary --check
```

Requires SWI-Prolog (tested with 9.0.4) and Node.js (tested with 24).

## Results on the bundled models

| Model | Legal states | Ordered state pairs | Compiled table entries | Table bytes | Compile time | Worst case (wasm instrs/attempt) | Throughput |
|---|---:|---:|---:|---:|---:|---:|---:|
| `rps.pl` (rock-paper-scissors) | 4 | 16 | 44 | 1,072 | 0.2 s | 310 | 26 M attempts/s |
| `cavern_tiny.pl` | 129 | 16,641 | 82 | 2,176 | 0.2 s | 506 | 32 M attempts/s |
| `cavern_large.pl` | 263,680 | 6.95 × 10^10 | 909 | 22,240 | 1.0 s | 722 | 27 M attempts/s |
| `cavern_large.pl`, unfolding off | 263,680 | 6.95 × 10^10 | 1,048,717 | about 30 MB | 131 s | | |

Throughput was measured with Node 24 on an Intel Xeon W-3223 (3.5 GHz), one
thread, 256 × 256 von Neumann grid, random legal initial states. 27 M
attempts/s on the large model is 406 sweeps/s at 256², or about 1,000 sweeps/s at 160².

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

**Code generation** (`lib/rd_codegen.pl`, `lib/rd_wasm.pl`). `attempt(a, b, u)`
starts with a `br_table` on A's top-level tag, which selects only the cases
compatible with that alternative. Each case is a straight-line block: mask
tests, key extraction, a row-total skip (`u >= total` means nothing in the row
fires: subtract and move on), then a scan of at most one row. Outcomes are
stored as `(rate, CBits, DBits)`. Copy-through fields are or-ed in with
shift/mask. `run(n)` draws an oriented bond with the high 32 bits of a
splitmix64 draw times the bond count, draws `u` from a second draw, and writes
both sites atomically. Von Neumann, hexagonal (axial) and Moore neighbourhoods
are runtime options. Physical time is `attempts / (bonds × M)`. Keys are
bounds-checked, so even illegal state codes cannot read outside the tables.

**Certificate** (in `model.json`). The worst-case number of wasm instructions
executed by one attempt is computed by counting the emitted code: for the
costliest A-group, every case's prefix plus one full row scan and the costliest
fire, plus the fixed per-attempt overhead of `run`. There is no runtime
recursion or allocation, and scratch memory is 16 bytes. Budgets on table size
per case, total table size and state width are enforced before any enumeration,
and an over-budget program is rejected with the clause, its key fields and their ranges.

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

* **Fewer instructions per attempt.** The worst case is dominated by per-case
  tests summed over an A-group. Next: dispatch on B's tag too, and *merge*
  cases in an (A-tag, B-tag) group into one table keyed on the union of their
  keys (the inverse of unfolding), chosen by the same cost model. Merging reuses
  the conjunction-tabulation machinery the overlap check already uses.
* **Demand analysis.** A key field is currently tabulated in full whenever the
  body mentions it. A body that only inspects part of a term (its functor, say)
  could key on that part.
* **Unary reactions.** Single-site events are written as pair rules and fire per
  bond. A `u(A, C, Rate)` form with per-site hazard needs its own proposal
  stream in the kernel.
* **Tighter bound.** M counts identity outcomes and uses pairwise test
  compatibility; a tighter M means fewer null proposals.
* **Geological autonomy and other projection certificates** (report section 3)
  can be read off the per-case read/write field sets but are not implemented.
* **Viewer.** `runtime/rd_runtime.mjs` decodes states and draws random legal
  states, but nothing yet connects a compiled module to a browser UI like
  `../rd-prolog-lab.html`.
* `models/cavern_tiny.pl` and `cavern_large.pl` embed `models/cavern_rules.inc`
  textually, since models cannot load files.
