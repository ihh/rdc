# Results log

Measurements and experiments, kept as they were recorded. Timings come from
different machines and dates, as each section says; treat them as a log, not as
current benchmarks.

## Results on the bundled models

| Model | Legal states | Ordered state pairs | Residual cases | Units after merging | Table bytes | Compile time | Worst case (instrs/attempt) | Throughput |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `rps.pl` (rock-paper-scissors) | 4 | 16 | 5 | 2 | 2,704 | 0.2 s | 342 | 40 M attempts/s |
| `cavern_tiny.pl` | 129 | 16,641 | 13 | 4 | 25,072 | 0.3 s | 432 | 51 M attempts/s |
| `cavern_large.pl` | 263,680 | 6.95 × 10^10 | 21 | 15 | 47,968 | 1.2 s | 534 | 41 M attempts/s |

Without unfolding, `cavern_large` needs 1,048,717 table entries and 131 s to
compile; unfolding brings that to 909 entries in 0.6 s before merging.
Merging and class compression then trade memory against instructions (see
"The storage/work curve" in [compiler.md](compiler.md)). Each attempt's worst case is the rule part
(159, 249 and 351 instructions) plus a fixed 183 for bond choice, two RNG
draws and the update. These figures are for mean steps, the default for
constant-rate models. Batches of 64 attempts with Gamma-distributed lengths
(`--epoch-batch=64`, see "Attempt epochs" in [language.md](language.md)) keep board-wide
fluctuations of the time; they add 986 to each worst case (one batch
refill, charged to every attempt) and cost `cavern_large` about 9% of its
throughput (34 M against 37 M attempts/s in one interleaved measurement).

Throughput was measured with Node 24 on an Intel Xeon W-3223 (3.5 GHz), one
thread, 256 × 256 von Neumann grid, random legal initial states: 41 M
attempts/s on the large model is 621 sweeps/s at 256², or about 1,600 sweeps/s
at 160². Measured along trajectories (`make perf`), `cavern_large` averages
about 310 instructions per attempt against its certificate of 534; the most
expensive attempt observed used 455.

The cavern models put a geology field, an occupant (none, or a person with
tribe, profession and energy) and signal channels in each cell. In
`cavern_large`, movement is compiled to a 32-entry table indexed by energy
alone: tribe, profession, the signal channels and the destination's geology are
copied bit-for-bit and never enumerated.

## Food webs and mean field

The world will be assembled from parts that sit near equilibria we can
predict. `rdmf.pl` exports a model's pair generator (states and channels,
from the reference semantics), and `tools/meanfield.py` derives the
mean-field equations from it: with rates per oriented bond and degree k,

    dp_s/dt = k * sum over channels (A,B)->(C,D) at rate R of
              R p_A p_B ([C=s] + [D=s] - [A=s] - [B=s]).

It finds every fixed point, including those on invariant faces (sets of
absent layer values that no channel can recreate, such as "no foxes"), and
reports the Jacobian eigenvalues, so a stable point is also uninvadable.
`--pair` adds the pair approximation (Matsuda et al. 1992), derived from the
same table: a channel on bond (A,B) changes that bond and the k-1 other bonds
of each cell, whose states are drawn from q(x|A) = P[A,x]/p_A.
`tests/foodweb_run.mjs` runs the lattice and a shuffled control (the grid
permuted every 0.05 time units, which removes neighbor correlations) and
prints layer totals beside both predictions. `make foodweb` does all of it.

### Which models the closures apply to

Both closures read only the pair generator, so they apply to any model with
finitely many states. `lib/rd_mf.pl` classifies a model by three properties
of its source. `rdc.pl` prints the result after the certificate and stores it
in `model.json` as `mean_field`; `rdmf.pl` prints it and exports it as
`class`.

| Source | Mean field | Pair approximation |
|---|---|---|
| constant rates | autonomous: fixed points, stability, trajectories | the same |
| `time(T)` or `time_basis/3` in a rate | time-dependent: trajectories only | the same |
| `r/6` | each pair's rates averaged over the directions (a site has one bond in each) | approximate: one pair law stands for every direction |
| `clock/2,3` with a shape other than 1 | approximate: long-run reaction frequencies agree, but clock memory is ignored | approximate |

With `r/6`, mean field uses each pair's rates averaged over the directions,
since a site has one bond in each. During the export, time is
symbolic: a time-dependent rate is written as a Python expression over t,
translated from the model's own rate term after `sinusoidal/3` is expanded
and declared basis functions are substituted (`periodic/3` becomes a call to
a piecewise-linear helper). `tools/meanfield.py` integrates both closures
with the rates at each t and skips fixed points.

`tests/test_meanfield.py` (`make meanfield`, and part of `make test`)
checks:

* the classification of models with constant rates, time-dependent rates,
  directions (`r/6`) and clocks, and that `rdc.pl` and `rdmf.pl` agree;
* geology alone, a noisy voter model whose mean-field equations are exact
  for the means: the stable fixed point has cave fraction 0.444444 and
  fertile fraction 0.135501, matching the closed forms to 10^-6. Its
  correlations are not exact. The pair approximation's cave/solid bond share
  is 0.333, between mean field's 0.494 and the exact 0.232, so the pair
  closure recovers about 60% of the correlation;
* two time-dependent decays, one sinusoidal and one periodic piecewise-linear:
  both closures match exp(-k ∫ r dt) at three times;
* `models/test/mf_dir.pl`: a state that decays at 2 on one bond only decays
  at 2 a unit in mean field.

`models/foodweb/` builds webs from tables (`web_rules.pl`): plants that
spread onto bare cells by soil type, herbivores that graze (eating is
reproducing, as in lattice Lotka-Volterra), a predation matrix, deaths,
movement, and self-limitation. Cells have layers c(Soil, Plant, Animal), so
animals walk over plants. Outputs close a nutrient cycle: grazing leaves dung
and a death leaves a carcass, both of which enrich the soil, and plants spread
faster on rich soil.

Findings so far:

* The shuffled control matches mean field to within 0.002 in every state,
  which checks the derivation, the rates and the time units end to end.
* With one species per cell, movement is only into empty ground, so it
  cannot mix a dense lattice: at 25 times the mobility, foxes in a
  grass-rabbit-fox chain stay at 0.12 against a mean-field 0.31. With
  layers, mobility mixes: the fox error falls from 0.065 to 0.042 to 0.022
  as mobility goes from 0.2 to 1 to 5, and the pair approximation is closer
  than mean field throughout.
* In the six-species web (grass, shrub, rabbit, deer, fox, wolf), the
  mean-field analysis predicted which tunings exclude a species before any
  lattice run: wolves eating foxes and rabbits shut foxes out; more shrubs
  feed deer and wolves and push rabbits below what foxes need. Slow,
  immobile shrubs grazed by deer collapsed into tight patches on the lattice
  (0.004 against 0.077, clumping index 221), a failure that neither mean
  field nor the pair approximation can see; faster shrub spread removed it.
* The current web has a stable interior mean-field equilibrium (leading
  eigenvalue -0.008) with all six species present. On the lattice all six
  persist in both seeds, with deviations up to about 0.1: foxes double (0.08
  to 0.10 against 0.044), feeding on clumped rabbits, and grass gains on
  shrub.

## Shelter, compactness and patrols

`models/settle/` asks whether compact settlements protect people better than
scattered huts. Cells are c(Ground, Animal); ground is a hut or wild ground
with a home gradient (levels 3 to 0) spreading out from huts. Wolves live on
deer, cannot enter huts, and kill someone in a hut at shield/1 times the
open-ground rate. Gatherers roam and return: outbound they drift down the
gradient and forage on wild ground, then carry food up the gradient and give
birth only in a hut. Hunters (a fraction of births, no reproduction) kill
adjacent wolves; patrolling hunters drift out to the gradient's edge and back,
wandering hunters move at random. Variants set the hunter fraction, patrol,
whether people can step past one another (pass/1), whether gatherers rest at
home after each birth (rest/1), and the shield. `node tests/settle_run.mjs
OUTDIR` lays out the same number of huts (6% of cells) as one compact block,
16 villages, or scattered single cells, and reports populations, the share of
people in huts, and where hunters spend their time.

On 128², two seeds, means over t = 750 to 1,500 (people = gatherers + hunters):

| setting | compact | villages | scattered |
|---|---|---|---|
| no hunters, people queue at doors | 84 | 257 | 2,553 |
| no hunters, people pass | 285 | 1,004 | 4,265 |
| patrolling hunters, pass | 327 | 1,181 | 6,058 (wolves 1,257 -> 45) |
| wandering hunters, pass | 313 | 1,011 | 5,793 |
| no hunters, rest at home, shield 0.5 | 151 | 331 | 273 |
| patrolling hunters, rest, shield 0.5 | 45 (1 seed extinct) | 37 (1 extinct) | 94 |

Compactness trades exposure at home against access. A compact block shields
everyone but its edge, but every foraging trip is long, and doors (the
perimeter) limit how fast people get in and out. Scattered huts put almost
every cell within three steps of home. When risk is taken on trips, scattered
huts win by an order of magnitude; when people spend more time at home and
huts shield less, mid-sized villages win and compact blocks still lose.
Hunters help only when numerous enough to suppress wolves locally (the
scattered layout, where wolves fall from 1,257 to 45); in small populations
they are a tax, a fifth of births that never reproduce. Patrolling keeps
more hunters in the band around a compact block (44% against 26% for
wanderers before people could pass, which also kept compact settlements from
dying out), but once people pass, patrol beats wandering by only 5 to 10%.

The deer-wolf system was tuned with the mean-field tool: at the first
setting mean field predicted wolves at 0.108 but they died out on the
lattice; at the adopted setting they persist at about 14% (mean field 22%).

## The cavern world

`models/world/` is the start of the report's civilization model, in modules
(`include/1`): state `c(Geology, Occupant, Plant, Scent)`, 2,612,580 states in
27 bits. `world.pl` includes `parameters.pl` and `core.pl`; each variant
(`world_nofarm`, `world_noscent`, `world_scarce`, `world_scarce_nofarm`)
replaces individual rates with `override/2` facts.

* Geology is a noisy biased voter model on solid (rock, fertile) and open
  ground: solid next to cave opens, cave next to solid fills in, and rare
  spontaneous flips seed defects, so the caves settle into blobs. Rates never
  read occupants, plants or scent. Its means and pair covariance are exact
  (spec, appendix D), and `tests/test_geology.mjs` checks them on
  `models/world/geology_alone.pl`: cave 0.445 against 0.444, fertile 0.135
  against 0.1355, cave/solid neighbor pairs 0.232 against 0.232, and the
  correlation at distances 1 to 16 to within 0.002.
* Portals (using `time/1`) bring immigrants until t = 100, then close.
* Plants seed next to fertile rock, spread at most three steps, and regrow
  stock. Food is the only energy source: everyone grazes; farmers also
  harvest into cargo, eat from it, and feed hungry neighbors (transfers
  conserve food) and sow a unit of cargo on a bare neighbor, making a plant
  that regrows but does not spread. Juveniles imitate an adult neighbor's profession at a rate
  proportional to the adult's energy, and rarely innovate.
* Tribal scent: people mark their cell, scent fades and spreads one level
  weaker; movement onto one's own tribe's scent is faster (x2) and onto
  another tribe's slower (x0.25).
* Construction: builders with energy to spare (cost 3) wall off empty cave
  scented by another tribe. A wall is an occupant of a cave cell, not
  geology, so geology rules never read it and cave that fills in takes its
  wall with it. Walls block movement, births and plants, and crumble slowly.
  No rule outside geology.pl writes the geology field, which keeps geology
  autonomous (lumpable); an earlier version let builders quarry rock and
  broke this.

`node tests/world_run.mjs out/world 128 3000 2 750` reports, per seed and
time: open-cave fraction, interface density, plant cover and stock, scent
cover, population, tribes and their effective number, segregation (the
same-tribe share of adjacent person pairs over the share expected from random
mixing), farmer and builder shares, energy, walls, rooms and people in rooms.
A room is a connected region of open ground (4-neighbor) of at most 100
cells with at least half of its solid boundary built wall.

On 128², two seeds each, at t = 3,000:

| variant | population | cave | plant cover | energy | farmers | builders | walls | rooms |
|---|---|---|---|---|---|---|---|---|
| world | 3,210 to 3,260 | 43% | 59 to 61% | 12.6 | 59 to 65% | 9% | 640 to 670 | 54 to 60 |
| scarce food (regrow / 4) | 860 to 1,210 | 42 to 44% | 44 to 47% | 8.8 | 55 to 58% | 9 to 15% | 300 to 360 | 10 to 23 |
| scarce, farming no advantage | 390 to 540 | 38 to 40% | 35 to 36% | 8.8 | 21 to 44% | 10 to 17% | 120 to 200 | 3 to 7 |

Earlier controls (t = 1,500, before construction): kin clustering alone gives
segregation 2.8 and scent raises it to 3.7; with farming that only moved
food (no sowing), the farmer share was the same with and without the
farming advantage.

Sowing makes farming productive, and selection now favors it: farmers rise
to 55 to 65% where they sow, against 21 to 44% (drift) where they cannot.
Under scarce food, sowing raises plant cover from 35 to 46% and roughly
doubles the population. Builders, who pay energy for walls with no return,
fall to about a tenth. With quarrying gone the open-cave fraction holds at
38 to 44%. Rooms form in every variant, more where people are numerous.

The world compiles in 15 to 20 s per variant and runs at about 5.3 to 5.5 M
events/s on the clocked kernel.

Default clock rates are per state: each state's bound is the maximum over
neighbors of its total outgoing hazard, computed over the bits the rules read
(narrowest ranges first, within the enumeration budget), so idle cells never
act and rock acts rarely. For shape-1 clocks this does not change the law; on
this model each event covers about 1.8 times more simulated time than with
per-alternative rates. `--trace` prints each clause's compile time and table
size; the whole compilation is bounded by a total inference budget (a rule
that read a whole occupant term once took over ten minutes to tabulate; with
its fields copied instead it takes milliseconds).

## Compile-time scaling

`python3 tools/bench_compile.py run [--limit S] [--jobs N] [--quick]` compiles
random flat models (S atom species, R random constant-rate rules, with and
without merging), the bundled models and any imported surface CRN examples
(`make scrn-examples`), recording compile time, the certified worst case
and table size in `bench/compile.json`; `plot` draws `spec/fig-compile.pdf`
(Fig. 1 of the spec). On a Xeon W-3223 (four compiles at a time, 600 s
limit):

![Compile time and certified worst case against species](../spec/fig-compile.png)

| S | R | compile (merging) | tau_max | compile (no merging) | tau_max |
|---:|---:|---:|---:|---:|---:|
| 64 | 1,024 | 6.6 s | 381 | 1.8 s | 1,034 |
| 256 | 4,096 | 52.6 s | 449 | 8.3 s | 1,077 |
| 1,024 | 4,096 | 88.7 s | 347 | 17.2 s | 587 |
| 1,024 | 16,384 | out of stack | | out of stack | |
| 4,096 | 4,096 | over 600 s | | 56.9 s | 147,021 |

Dispatch on a state's tag stops at 1,024 values, so beyond that every
attempt runs every unit's tests. Structured models compile quickly at far
larger state counts (cavern rules, 263,680 states: 4.3 s; cavern world,
2.6 M states: 17 s). Building the benchmark exposed two quadratic analyses,
now indexed with byte-identical output: the uniformization bound (64
species, 256 rules: 120 s to 1 s) and grouping units by dispatch key.

Pipeline (`models/games/pipeline.pl`: 12,389 states, 1,952 cases, 765
units in 168 dispatch groups) took 347 s to compile, and takes about 76 s
now with byte-identical output (user CPU on one machine; the in-browser
compiler under Node: 352 s to 93 s). Most of the time had gone to copying.
A yall lambda handed to `maplist`, `foldl` or `include` is copied at every
call, with whatever its free variables are bound to, and unfolding called
one naming the whole model and cell type for every goal of every clause:
`copy_term` took half of each direction's analysis. The hot paths use
plain predicates now. The other changes, all keeping the output:

* rows are read through terms with an argument per key (`arg/3`) instead
  of assocs, and class signatures are lists of row numbers;
* a merged table is built by walking its keys in order, each component's
  digit adding a fixed amount, read from a table, to each unit's own key;
* a candidate merge is given up as soon as the product of the class
  counts found so far passes the cap (half the candidates fail);
* raw merged sizes and compressed pair merges are kept for the whole plan,
  since the same pairs recur across dispatch groups;
* the output fields a copy program leaves to a link are found once per
  program, side, alternative and width;
* the matcher and the output encoder skip alternatives of another functor
  before copying them;
* the wasm encoder no longer leaves a choice point per instruction. Those
  kept every earlier frame alive: Pipeline compiles within a 384 MB Prolog
  stack, where it needed between 384 and 512 MB.

The second round aimed at the models the games are growing into. Pipeline
with hit points, buffs, 5-bit object slots and gases has 181,198 states in
20 bits and 2,157 cases; copies of it with a 2-bit and a 4-bit field added
to every runner state (a level the rules carry from input to output) have
697,294 and 2,761,678. User CPU and peak resident memory of a native
compile (one machine, with other work running alongside; "cached" is a
second compile, everything from the cache):

| Model | States | Before | After, cold | After, cached |
|---|---:|---:|---:|---:|
| Pipeline | 12,389 | 78.6 s, 688 MB | 69.5 s, 472 MB | 10.7 s |
| Pipeline with hit points | 181,198 | 151.3 s, 886 MB | 83.1 s, 820 MB | 16.9 s |
| the same, 2-bit field | 697,294 | 160.0 s, 1,094 MB | 84.3 s, 873 MB | 17.6 s |
| the same, 4-bit field | 2,761,678 | 169.4 s, 2,126 MB | 84.0 s, 866 MB | 17.6 s |
| circuits | 38,555 | 33.3 s, 236 MB | 34.6 s, 211 MB | 3.3 s |
| cavern_large | 263,680 | 1.9 s | 1.9 s | 0.8 s |
| world | 2,613,140 | 3.8 s | 3.5 s | 1.9 s |

The added fields now cost nothing: compile time and memory grow with the
fields the rules read, not with the state count. Before, two stages grew
with the states. Legality checks (`inputs_can_be_legal`, bond fix-ups,
site classes, keyed tables) called the tabled `cell/1` on partly bound
states, and each such call tabled every legal state it matched (2.1 GB at
2.8 M states); they now go through `'$rd_legal'/1`, tabled with one answer
per call variant (whether some legal state matches), over an untabled copy
of `cell/1`. And the per-state clock bounds (`refine_clocks`, 69 s of the
hit-point model's 151) summed, for each of up to 65,536 keys of each
alternative, every unit of every dispatch group and of each direction's
groups; each unit's contribution is now tabulated over the few key
components it reads, each group's sums and each direction family's maxima
over the union of theirs, visiting only positive entries (the floats are
summed in unit order, so they are the same), and a key costs one lookup
per family (69 s to about 16 s, 10.1 s to 3.1 s on Pipeline).

In the browser compiler under Node, Pipeline compiles in 80.3 s (87.6 s
before, peak resident memory 916 MB against 1,273 MB); the same instance
recompiles it after a one-rule edit in 11.5 s, and a fresh instance given
the cache the viewer keeps in IndexedDB in 12.8 s. Pipeline with hit
points compiles in 93.2 s (161.1 s before), and after a one-rule edit in
17.3 s. It had stopped fitting: the browser's SWI-Prolog has 2 GB of
WebAssembly memory and a 1 GB stack, and the round's first changes left
more garbage on the global stack in the clock bounds, and the wasm
encoder copied each section's bytes twice. Now each group's table is
folded into its family's maxima and dropped, the stack is collected
before an alternative's keys are visited, an alternative returns its
distinct clock classes and each key's index among them rather than a
class term per key, and the encoder builds sections and functions as open
lists spliced into the module. Natively the model compiles within a 320 MB
stack, which the compiler before this round did not (peak resident memory
under Node is 1,521 MB against 1,332 MB before: the in-memory cache).

With the cache (see [compiler.md](compiler.md)), a rebuild after an edit to one
rule's rate re-analyzes that rule in each direction and re-merges the
groups it reaches; the rest of a cached compile is the link, the reading
of the cache and the game metadata: 10.6 s for Pipeline, 16.8 s for the
hit-point model (user CPU, native). A cold compile
of the hit-point model now spends about 22 s analyzing (tabulating each
clause in each of the Moore world's directions), 26 s compressing and
merging units, 16 s on clock bounds and 11 s on the game's character keys.

The third round began with the browser's memory. Its SWI-Prolog grows a
stack by allocating a larger block and copying, and WebAssembly memory
never shrinks, so each growth leaves the old block as a hole that only
smaller allocations can reuse: the memory a compile takes is near the sum
of the last few sizes its global stack passes through, not the largest.
SWI-Prolog sizes the stack after a garbage collection to three times what
the collection leaves (the stack's `factor`); the browser's compiler sets
the factor to 1, so that the stack follows the live data, which on its
own takes Pipeline with hit points from 1,006 to 624 MB at no measurable
cost in time there (natively it costs about a tenth of the compile, and
rdc keeps the default). The stack grows with the data alive at a stage's
peak, so the rest of the work was to keep less alive at once:

* the per-state clock bounds kept, while an alternative's family tables
  were made, each unit's largest row totals once for every group and
  direction (findall copies them), and each unit's table over the chosen
  components dense, a float for each of up to 65,536 keys: 200 MB for
  Pipeline's runners. A unit's table is now made once, as it is first
  met, from its row totals, which are garbage at once, and kept sparse
  (only its positive entries are ever read);
* the module's bytes are a string: a list of 2.8 million byte codes is
  67 MB of terms, the string 2.8 MB, and each unit's table bytes, each
  function's code and each data segment are made compact as they are
  made;
* the cases' metadata is taken before the units are planned, and the IR
  is not referred to after the tables unless an option reads it, so that
  it is garbage while the module and the game's metadata are made;
* choice points kept work alive: `nth0/3` with an unbound index searches,
  and leaves one, and it ran for every outcome of every case as the
  units were made and for every candidate merge; `retract/1` left one in
  the cache's hit counter, in the loop over the clauses. A choice point
  keeps the frames below it, and with them all that a loop made. Each
  direction of an `r/6` model is also analyzed under `once/1`, its cases
  equal to another direction's share one term (an `r/5` clause's cases
  recur in all eight directions of the Moore world, which held eight
  copies until they were merged), and only the merged IR's uniformization
  bound is computed;
* a legality test of a ground state calls the untabled copy of `cell/1`
  directly: the game's keys tested a quarter of a million of Pipeline's
  states, each a table of its own (78 MB);
* the cache keeps its entries serialized.

Native user CPU and peak resident memory (one machine, other work
alongside), and the browser's compiler under Node; round 2 against now
("warm": a second compile, everything from the cache; the next Pipeline
is the Pipeline agent's model with neck and body segments, 248,905
states, 2,573 cases):

| Model | Native cold | Native warm | Browser |
|---|---:|---:|---:|
| Pipeline | 100.0 s, 803 MB -> 84.9 s, 454 MB | 26.6 s -> 13.8 s | 113.2 s, 1,165 MB -> 94.6 s, 527 MB |
| Pipeline with hit points | 84.8 s, 782 MB -> 78.3 s, 503 MB | 17.5 s -> 11.6 s | 99.5 s, 1,486 MB -> 88.7 s, 624 MB |
| the next Pipeline | 126.1 s, 1,045 MB -> 112.2 s, 995 MB | 31.0 s -> 17.7 s | out of stack (1 GB) at 2,092 MB -> 123.4 s, 845 MB |

The next Pipeline would not compile in the browser before this round.
Natively it still peaks near 1 GB: its stack reaches 776 MB in the clock
bounds of the runner's 65,536 keys, and the cache holds 94 MB of the raw
outcomes described below.

An edit to `cell/1` used to miss every entry of the cache, since it
changes every code; now each clause's raw outcomes, the merged groups
whose units keep their bits and the game's keys survive it (see [compiler.md](compiler.md)
). A rebuild of Pipeline from the cache after adding a fixture
value (`fixture(moss).`, which shifts the codes of every fixture after it)
takes 49.6 s natively (113.4 s before), after adding a state (`cell(moss).`)
60.0 s, and in the browser's instance, from one compile to the next,
58.5 s (108.0 s before; peak 810 MB against 1,270 MB). The body runs for
912 of the 285,679 tuples; what is left is the work that reads the codes:
unfolding's choices and matching (about 10 s), encoding the outcomes
(5 s), re-merging the groups whose units changed (11 s, 22 s for the new
state, which adds dispatch groups) and the clock bounds of every
alternative whose groups changed (9 s).

A cold compile of Pipeline now spends about 25 s analyzing, 29 s
compressing and merging units (half the candidate pairs fail the cap, and
each costs a merged table and its classes), 10 s on clock bounds and 10 s
on the game's character keys (13.8 s warm). The game stage had made the
representative states of every class of every alternative for each
character, 35% of a warm compile; it makes those of the character's own
alternatives, cached, and the test whether a key raises a rate is tabled.

The fourth round removed the compile work that grew with the legal
states or with the product of the read fields' ranges. Pusher with a bag
of K slots that every reaction copies (`models/test/scale_bag.pl`, K = 1
to 6, `tests/test_scale.mjs` in `make test`) found each step in turn:

* *Type inference* enumerated the player's `obj/1` component (12 x 16^K
  values) to factor it: 1.6 s at K = 2 and 19 s at K = 4. A component that
  is one call of a predicate whose clauses are products of independent
  goals, with distinct functors, now gets its type from the clauses,
  recursively, when it has more than 4,096 values (0.03 s at K = 6).
  Smaller components are enumerated as before, so their types and codes
  are unchanged.
* *Legality of states with open fields* (`legal_state/2`: keyed tables,
  the game's classes, the analysis's inputs) called `cell/1`'s tabled
  helpers, which tabled every matching state (out of table space at
  K = 6). It is decided on the type now, where the type is exact (every
  alternative but those whose ports `cell/1` correlates).
* *The blank state* was the first of a findall over the first `cell/1`
  clause, which listed every state; past 2^20 states it is found depth
  first without tables.
* *Tool patterns* (`overwrites/2`) keyed on a whole neighbor were tables of
  its codes; past 2^16 entries the body is run once with the fields
  symbolic (true or false for every value), or split by the alternatives
  of the union.
* *Keyed per-state tables* read each field through classes of its values
  ([games.md](games.md)), and a character's classes are made over its own
  alternatives (the bag model's character keys took 116 s over every
  alternative's classes, now nothing).
* *The game's key analysis* bound each field of the partner that a rule
  reads to each of its values when the rule sums lookups; for Pipeline's
  put-into-bag rules, five slots of 16 values, that was a million runs a
  group and ran the compile out of its stack. Fields are bound now while
  their combinations stay at most 4,096, the rest left to the body.
* *The module writer* held the attempt and enumerate functions as
  instruction lists until the module was written, the compile's largest
  terms with a few hundred units of code, since a unit of code whose
  patterns match many pairs of tags is copied into every dispatch group it
  can run in. A unit of code's statements are now made once per function
  and shared by every group, its code is lowered and encoded once, and
  each arm of the dispatch is encoded to bytes as soon as it is lowered, and each function as soon as it is made
  (the same bytes; the static counts the certificate reads are kept with
  them; a profiled build, which instruments the instructions, keeps the
  lists; the encoded parts are joined as strings, since the browser's
  Prolog ran out of stack walking a megabyte of them as a list). A choice point was left for every leaf-table and class-map load,
  every indicator and every item the encoder wrote (indexing does not tell
  those clauses apart), and each kept everything made before it alive;
  they are cut. The bag probe's code stage took the stack from 776 MB to
  1,600 MB before.
* *Per-key clock bounds* class an alternative's states by up to 65,536
  keys; in a model with units of code, whose bounds do not depend on a's
  fields anyway, by up to 4,096 (the bag probe's per-key tables took the
  stack past 1 GB), a looser bound and still valid.
* *Clauses whose tables grow with the fields they read* (a whole neighbor,
  every slot of a bag) lower to code under `--lower=auto`: symbolic unions,
  rates with key and idle indicators, copies into fields of another type
  and joint outputs ([compiler.md](compiler.md), "The code lowering").

| K | states | before (native) | now: CPU, peak stack |
|---:|---:|---:|---:|
| 1 | 2,193 | 22 s, 173 MB | 6.7 s, 49 MB |
| 2 | 34,833 | 78 s, 419 MB | 5.8 s, 25 MB |
| 3 | 557,073 | out of stack | 6.2 s, 12 MB |
| 4 | 8,912,913 | | 4.9 s, 12 MB |
| 5 | 142,606,353 | | 4.7 s, 12 MB |
| 6 | 2,281,701,393 | out of table space | 5.1 s, 12 MB |

("before" is this round's first measurement, with symbolic unions already
in; the K = 6 module matches the reference on 2,000 sampled pairs.)
`models/test/bag.pl`, a pushable six-slot bag (83,886,146 states), compiles
in 3.2 s and 57 MB, with take and put rules in code, its stall rule keyed
on a symbolic union, and an icon table of 68 classes.

The two Pipeline walls of `spec/pipeline-queue.md`, as probes kept out
of the build (a copy of `models/games/pipeline.pl` each), now compile with
`--lower=auto`, natively with a 2 GB stack (`swipl --stack-limit=2g`; the
default 1 GB runs out in the per-key clock bounds) and in the browser's
compiler, whose 1 GB stack is enough (its stack follows the live
data). User CPU and peak resident memory, one machine with other
compiles alongside; typical and worst attempts from `tests/perf.mjs`
(N = 64, two windows a scenario):

| Model | States | Native | Browser | Table bytes | Worst case | Mean attempt (worst seen) |
|---|---:|---:|---:|---:|---:|---:|
| Pipeline (main, tables) | 330,880 | 171 s, 964 MB | | 3,758,344 | 21,329 | 1,687 to 1,957 (2,215) |
| six-slot bag | 84,216,961 | 587 s, 1.56 GB | 614 s, 1.43 GB | 4,237,760 | 30,354 | 1,403 to 1,468 (2,323) |
| separate buff field | 945,280 | 634 s, 1.86 GB | 663 s, 1.59 GB | 8,726,832 | 90,621 | 1,569 to 1,639 (2,735) |

Both browser modules are byte-identical to the native ones, and 16,000
sampled pairs of the bag's module match the reference. Most of each
compile is the analysis (460 s for the bag, 510 s for the buff field): the
fight clauses, keyed on both runners' kits (5.8 x 10^11 raw entries), take
about 30 s each per direction to lower, mostly their leaf tables, where the
tables took a similar time with derived keys. The buff field's off hand of
66 values has codes up to 2,433 (a union of constants and a nested
product), so keys on it span its codes; leaf tables are now indexed by a
value's place among its codes rather than by its code. Its worst case is
high because some units of code are long (the certificate counts every
path of the costliest arm).

To adopt the bag, a Pipeline author writes it as the probe does: a
top-level alternative `bag(S1, ..., S6, M)` whose `cell/1` clause is a
conjunction of independent one-slot goals (a product the compiler never
lists); take and put rules that test slots with patterns and copy the
rest; the pip icon as a sum of one-slot lookups (the icon table classes
each slot by empty or not; a bag nested inside another alternative of
several would have its slots read whole); and `compile_option(lower(auto)).`
in the model, so that the viewer compiles it the same way. For the buff
field nothing in the rules has to change, only the option.

The fifth round took Pipeline (with `compile_option(lower(auto))`, the
daylight version) from 916 s to 324 s natively and from 1,009 s to 365 s
in the browser's compiler, every bundled model's output the same but
one change to Pipeline's descriptions, below. `RDC_STAGES=1` prints each
stage's CPU time and memory on stderr (`rdc-stage`, as in the table);
`RDC_CLAUSES=S` prints each clause analysis and each clause's character
keys that took S seconds or more, and the analysis now reports each
direction as a stage of its own. User CPU of a cold compile (a new output
directory, so an empty cache), one machine with other compiles alongside;
the browser's compiler under Node:

| Stage | Native before | Native after | Browser before | Browser after |
|---|---:|---:|---:|---:|
| load | 5.4 s | 1.3 s | 7.4 s | 1.3 s |
| analysis (8 directions) | 522 s | 123 s | 582 s | 140 s |
| plan_units (compress, merge) | 179 s | 50 s | 201 s | 60 s |
| refine_clocks (bounds, clock classes) | 77 s | 42 s | 83 s | 45 s |
| game (character keys, descriptions) | 97 s | 76 s | 102 s | 91 s |
| the rest (tables, code, module, JSON) | 35 s | 32 s | 34 s | 29 s |
| total | 916 s | 324 s | 1,009 s | 365 s |

Most of the time had gone, again, to work done over and over:

* *Lambdas over large terms.* A yall lambda is copied at each call with
  whatever its free variables are bound to. The code lowering evaluated an
  arm's expressions through `maplist([X, Y]>>ev(X, Leaves, ...), ...)`,
  copying every leaf table at every operation, and bounded an arm by a
  `foldl` whose lambda held the assignment; the projectiles' landing
  clause (a 3,123-path arm over 3,416 assignments) took 63 s in each of
  the four orthogonal directions, now 1.5 s. Leaf tables, flag tables and
  code tables were filled by a `memberchk` per index inside a lambda that
  copied the list (quadratic in the table); they are now a walk of the
  sorted pairs. The game layer's sums, the row totals the bounds read and
  the analysis's legality test (`type_legal/3` counted a state's
  variables through `aggregate_all` for each of 278,000 tests) are plain
  loops.
* *An arm's bound path by path.* An arm's bound is the largest sum
  over the assignments of the expressions its paths test. Each path now
  adds its upper end to the assignments its facts allow, a product of a
  few values each, in path order, so each sum is the same floats.
* *Set semantics within an arm.* Each path was compared with every
  earlier path; now the earlier paths with the same effects and whose
  fixed bits agree are found through groups by effect and computed-bit
  masks, and only those are tested for distinctness.
* *Merging.* Each round of a group's merging rebuilt every candidate pair
  and checked each against a list of failed pairs. The candidates are now
  kept sorted from one round to the next: a merged unit takes the place
  (and rank) of the first of its two, so the order is the order of places,
  the candidates of the two merged units leave, and the merged unit's are
  merged in. The sequence of merges is the same.
* *Per key value.* With latest-held keys every bound is taken for each of
  Pipeline's 14 key values. A unit of code's bound per key value was
  recomputed in every dispatch group it is copied into; it is now kept by
  a hash of its arms. The interval analysis walked the whole pair program
  once per key value; it walks it once into a tree of the same sums and
  maxima, evaluated for each value. The clock classes' unit and family
  tables are kept by hashes of their contents, and those made without a
  key value serve every value.
* *Smaller items.* Finding the helper predicates when loading a model was
  quadratic (5.4 s to 1.2 s); a proof with no side effects skips the three
  `findall`s that sorted its effects (SWI-Prolog 9.0's `findall` costs a
  cleanup handler); derived-key rewrites are memoized in the recorded
  database, keyed by their hash, with only the inputs' variables stored;
  each direction reuses the cell type.

Pipeline's descriptions changed in one respect. `describe/3` takes the
first answer of its body, and the body ran in the tabled module, where a
table's answers come in an order that depends on the calls made before
and on the order the atoms were made in: a dagger belongs to a thief and
to a magic user, and the description of a dagger to a fighter said either
"a thief's" or "a magic user's" from one build to the next (main's build
says the second, the build before it the first). The body now runs
untabled, its answers depth first in clause order (`rd_unfold`'s bounded
solver, the tabled body only past its budget of steps), as the
description's specification says, so it says "a thief's" whatever else
the compiler does. The same instability made a warm compile miss every
clause analysis in the cache: `time_basis/3` is tabled, its answers came
in either order, and the cache keys hold the bases. They are now sorted
by name (every use looks a basis up by name).

The cache (natively the same output directory, so its cache file; in
the browser the same compiler instance):

| Rebuild | Native before | Native after | Browser before | Browser after |
|---|---:|---:|---:|---:|
| warm (nothing changed) | 227 s | 89 s | | 87 s |
| one rule's rate edited (the projectile landing rule) | 835 s | 89 s | 281 s | 92 s |

A warm compile spends its time on what is not cached: the link (tables,
code and module, about 17 s), reading back each dispatch group's merged
units and each alternative's clock classes (16 s and 9 s), the game
layer's per-state tables and descriptions (23 s) and loading the cache
file and the model (3 s). After the one-rule edit the compile
re-analyzes that rule in each of the four directions it fires in (the
unit of code the rule lowers to, 4 of 1,518 clause analyses),
re-compresses 28 units, re-merges 2 of 194 dispatch groups and re-makes
the clock classes of the projectile's alternative; everything else comes
from the cache, so the edit costs what a warm compile costs. Before,
the clock classes of an alternative were keyed by every alternative's
bound, so a change to any rate re-made all 17 alternatives' (32 s); they
are keyed by the alternative's own bound now. (The 835 s before is a
compile that missed every clause analysis in the cache: the time-basis
order described above had flipped since the compile that wrote it.)
`RDC_CACHE_MISSES=1` names each miss on stderr, by the kind of entry and
its hash, which is how the flipped keys showed.

What is left: the analysis is the body runs and lowerings themselves
(24 s for each orthogonal direction, 6 s for each diagonal); merging is
the 3,201 pair merges tried, half of which fail the cap; and 40 s of the
game layer is the runner's `use` blow, whose keys are found by running
the clause for every class of the runner against every partner it reads
(about 1.5 million runs of the body in all).

The sixth round took Pipeline from 339 s to 230 s natively and from
396 s to 265 s in the browser's compiler, a warm compile from 107 s to
48 s natively and from 115 s to 47 s in the browser, and a compile after
a one-rule edit from 109 s to 61 s and from 120 s to 65 s, every bundled
model's output the same: the
134 models of `viewer/compiler/sources.json` that compile give the same
model.wasm, model.json and agent.json as the compiler before the round,
and the 59 it rejects are rejected alike. CPU time by stage
(`RDC_STAGES`) of a cold compile, one machine, each pair of columns under
the same load; the browser's compiler under Node:

| Stage | Native before | Native after | Browser before | Browser after |
|---|---:|---:|---:|---:|
| load | 2.5 s | 2.6 s | 2.9 s | 3.2 s |
| analysis (8 directions) | 120 s | 103 s | 141 s | 120 s |
| plan_units (compress, merge) | 49 s | 41 s | 61 s | 51 s |
| refine_clocks (bounds, clock classes) | 42 s | 30 s | 47 s | 34 s |
| game (character keys, descriptions) | 74 s | 16 s | 92 s | 20 s |
| drift (lib/rd_drift.pl, new since round five) | 25 s | 11 s | 26 s | 13 s |
| the rest (tables, code, module, JSON) | 27 s | 25 s | 27 s | 25 s |
| total | 339 s | 230 s | 396 s | 265 s |

A second compile of the same model (warm), and a compile after editing
one rule's rate (the ray's step over open floor, which re-analyzes it in
each direction it fires in), each through the cache:

| Stage | Warm, native | Warm, browser | Edited, native | Edited, browser |
|---|---:|---:|---:|---:|
| analysis | 7.0 -> 6.9 s | 4.6 -> 4.8 s | 7.1 -> 7.1 s | 8.4 -> 8.3 s |
| plan_units | 15.4 -> 3.1 s | 19.1 -> 3.8 s | 16.4 -> 4.2 s | 19.9 -> 5.2 s |
| refine_clocks | 10.0 -> 6.3 s | 11.1 -> 6.9 s | 10.4 -> 6.7 s | 11.8 -> 7.4 s |
| game | 22.3 -> 6.4 s | 28.3 -> 7.7 s | 22.2 -> 6.6 s | 27.8 -> 7.6 s |
| drift | 24.3 -> 0.0 s | 25.8 -> 0.1 s | 24.4 -> 11.5 s | 25.2 -> 12.5 s |
| the rest | 28.5 -> 25.6 s | 26.4 -> 23.4 s | 28.7 -> 25.4 s | 26.4 -> 24.2 s |
| total | 107.3 -> 48.3 s | 115.3 -> 46.8 s | 109.2 -> 61.4 s | 119.6 -> 65.1 s |

Peak resident memory of the native cold compile went from 2.55 GB to
2.33 GB, and the browser's compiler's from 1,595 MB to 1,437 MB.

`RDC_PROF=from:to` profiles the compile between two stages, named by
their `RDC_STAGES` labels (`mean_field:plan_units` is the merging; pairs
are separated by commas), and prints each profile when its stage ends.
It is how the costs below were found, in order of what they saved:

* *The game layer's keys.* The runner's `use` blow found its keys by
  running the fight clause for each class of the runner against every
  partner it reads, 1.5 million runs and 10 s in each of the four
  orthogonal directions, though each class has one answer: the `use`
  key, the runner unchanged. A group of source states now stops as soon
  as it has every answer it could give. The keys a clause can read are
  found from the clauses: each helper predicate is summarized by the
  keys its proofs can name (a constant, or the value of one of its
  arguments at the call), to a fixed point over the helper clauses.
  Where the source's new state is fixed by the group's values (it copies
  fields no run touches), an answer is a key and whether the outcome
  swaps, so a clause that reads one key and cannot swap has one answer
  per group. Where the keys are not known from the clauses (a key read
  from a table), the runs go on as before.
* *The game layer's tables.* A clause's key effects held, for every
  state of the character's kind, the state and its new state as terms,
  and were read back from the cache twice per clause: half of a warm
  compile's game stage. They are now kept by each state's place in the
  kind, without the outcomes that leave the character as it was (the
  key roles never read those), and each clause's are read once. The
  states of each case are grouped by their places rather than as terms,
  which findall copied. The facing icons are in the cache.
* *The drift table* (lib/rd_drift.pl) ran lambdas over every transition
  of its signatures and its integration; each state's group, its jumps
  in each scenario, its clock's mean and each key's transitions are now
  found once, and the table is in the cache, by a hash of the loaded
  model, its cell type and its keys.
* *Clock tables for each key value.* With latest-held keys, the
  per-state clock bounds make the units' and families' tables for each
  of Pipeline's 14 key values. A unit that reads no indicator has the
  same table at every value, and a unit reading key k has one table at
  value k and another at every other; the tables made for one value are
  now kept for the next, and a unit that reads no indicator is not looked
  at again. The rule ranges an alternative's units read were chosen
  from a list with a range for every unit of every group, mostly
  repeats; each is now tried once.
* *More of the link in the cache.* Each dispatch group's hazard bound
  for each key value (a tree of sums and maxima over its units, made and
  evaluated every compile) and each unit of code's bounds per key value
  are kept by hashes of their units. The rates are tested for chords (a
  rate that acts only with two keys held) once each, where the test ran
  for every outcome with a rate, a quarter of a million.
* *Analysis.* Unfolding gives up a candidate as soon as its branches'
  sizes pass what it may total. A derived key's group lists its field's
  values once per type, and a filter's result is kept. A tabulation
  collects each tuple's outcomes without the tuple's inputs, which
  findall copied into every outcome and only messages read; a ground
  output state's code and legality are kept for the analysis; a rate
  that is a number skips the tests for time and bases. A leaf function's
  answers are kept by the goal and its arguments' values, so the same
  leaf in four directions is tabulated once. The legality tests' memo
  is clauses, where an assoc in a global variable was copied whole at
  each new entry. The unfolder's overlap test stops the combined
  clause's tabulation at its first outcome.
* *Smaller items.* Lambdas copied at every call in the per-key bounds of
  units of code, the clock classes and the timed rates are plain loops.
  A unit of code's leaf bytes were appended to an accumulator inside a
  lambda that copied it, quadratic in its leaf tables; the module's
  parts are joined as strings rather than written to a stream byte by
  byte.

Two inference budgets that decided outputs are counts of steps now. An
inference limit counts differently in the native SWI-Prolog and in the
browser's WebAssembly build (rd_unfold, `bounded_true/2`). The derived
keys' groups (lib/rd_derived.pl) ran under a limit of 2,000,000
inferences; they are searched through the same depth-first solver as the
legality tests, under 2,000,000 steps (a clause entered or an answer
given). The game layer's runs had a limit of 5,000,000 inferences and
past it took the answers found so far; 14 of Pipeline's groups reached
it. They are capped at 100,000 partners now, and with the early stop no
group of Pipeline's comes near (the most is 15). No bundled model reaches
either budget, which is why the outputs did not change. The code
lowering, the drift table and the compile's overall budget still count
inferences.

What is left: the analysis, 103 s, is the body runs, the processing of
their outcomes and the code lowering in each direction's share of the
states (about 20 s for each orthogonal direction, 5 s for each
diagonal), and unfolding's search, which weighs about 9,000 candidate
unfoldings a direction and keeps few; merging is 41 s, 3,201 pair merges
of which half fail the cap; the clock bounds 30 s, of which 6 s is
collecting garbage after each alternative's tables. The levers left are a
sound lower bound on a merge's compressed size, to skip the failing
merges without making them; sharing the analysis between directions
related by a rotation of the world, which needs a proof that the model is
symmetric under it; and, for a warm compile, the link (tables, code, the
module and model.json, 25 s), which runs every time.

The seventh round took Pipeline from 226 s to 207 s natively and from
269 s to 247 s in the browser's compiler, every bundled model's output
the same: the 134 models of `viewer/compiler/sources.json` that compile
give the same model.wasm, model.json and agent.json as the compiler
before the round, and the 59 it rejects are rejected alike. CPU time by
stage of a cold compile, and of a warm compile and one after the
one-rule edit of round six (the ray's step over open floor), one machine,
each pair of columns under the same load; the browser's compiler under
Node:

| Stage | Native before | Native after | Browser before | Browser after |
|---|---:|---:|---:|---:|
| load | 2.5 s | 2.6 s | 2.9 s | 3.0 s |
| analysis (8 directions) | 100.3 s | 79.0 s | 120.8 s | 98.3 s |
| plan_units (compress, merge) | 41.2 s | 42.4 s | 52.5 s | 52.4 s |
| refine_clocks | 29.4 s | 30.2 s | 35.3 s | 34.6 s |
| game | 16.1 s | 16.0 s | 19.1 s | 21.2 s |
| drift | 11.4 s | 12.8 s | 12.3 s | 12.6 s |
| the rest (tables, code, module, JSON) | 24.7 s | 23.7 s | 25.9 s | 24.6 s |
| total | 225.6 s | 206.7 s | 268.8 s | 246.7 s |

| Rebuild | Native before | Native after | Browser before | Browser after |
|---|---:|---:|---:|---:|
| warm (nothing changed) | 48.4 s | 48.3 s | 46.8 s | 46.4 s |
| one rule's rate edited | 61.4 s | 63.7 s | 64.5 s | 66.5 s |
| a rule no mover initiates edited | (61 s) | 49.6 s | | |

The aim was two to three minutes; the round reached three and a half
natively, four in the browser.

*Rotation sharing* (`lib/rd_sym.pl`; the soundness condition is in
spec/rdc-spec.tex, "C.5 Rotation sharing"). An r/6 clause is analyzed
once for each direction, its direction variable bound to that direction,
and Pipeline's analysis took about 20 s in each orthogonal direction of
the Moore world and 5 s in each diagonal one. Where the model is
symmetric, the analysis for one direction is the analysis for another
relabeled, and the compiler now derives it so. The relabeling comes from
a typing of the program: the argument positions a variable occupies are
joined into classes, and a class holds directions when it meets
direction/1, the world's relations, or a place where two of a clause's
instances differ. A rotation or reflection of the lattice moves an
integer only at such a position. Where a helper's fact, turned, is no
fact but differs from exactly one in its atoms, those atoms are renamed
in their class: a quarter turn takes the arrow key `right` to `down`
(key_dir/2) and the pipe axis `h` to `v` (aligned/2). A clause's
analysis for a direction e is mapped from its analysis for an earlier
direction d when its instance for e is the image of its instance for d;
its body is plain (no direction in arithmetic, no variable the
relabeling can move in another built-in, nothing whose result depends on
the order of answers unless the relabeling leaves it alone); every
helper it reaches maps its clauses onto its clauses; and the key fields
of each case are closed under the relabeling. A helper clause that uses
a direction in arithmetic is checked by its answers instead (`left(D, L)
:- orth(D), L is (D + 6) mod 8` maps its four answers onto themselves
under a quarter turn), and a turn by a fixed amount, `E is (D + K) mod 8`,
commutes with every rotation. The mapped cases are relabeled on the
codes, field by field; their rows are sorted again, their branch numbers
renamed by the permutation of each unfolded helper's clauses, and they
and the unfolding steps are put in the order the unfolder gives them, so
that each is the term the analysis would make. `RDC_SYM=check` analyzes
every mapped clause directly as well and stops at a difference (there is
none on the bundled models), `RDC_SYM=report` names each clause's
decision on stderr, and `RDC_SYM=off` turns the sharing off.

On Pipeline, 288 r/6 clauses have an instance in a direction after the
first they appear in, 1,220 such instances in all, and 964 of them are
mapped. 35 clauses share in no direction: 22 have a case lowered to code
(the fights at lines 1096 to 1101, the snake's head at 1382 to 1407, the
Bresenham projectile at 1958 to 1966, among others), 7 read a derived
key (the wind's and the impulse's shoves of a runner, 1864 to 1870), 4
reach key_dir/2 under a relabeling that cannot rename its keys (the
lone head's turns, where `left` and `right` also name veers), and 2 carry
a bond (the rope, 2349 and 2350). 19 clauses share under half turns but
not quarter turns, since they reach horizontal/1 and vertical/1, two
predicates a quarter turn would exchange.

The typing costs 1.6 s once per compile that analyzes an r/6 clause,
which is why the edited compile is 2 s slower: it re-analyzes the ray's
clause in every direction, typing first.

*The JSON writer* (`lib/rd_json.pl`). model.json and agent.json are
written with the library's layout, byte for byte, by a writer that keeps
the indent and width as arguments rather than in a record and skips the
library's hook and option lookups for each value: Pipeline's 10 MB from
4.6 s to 2.9 s.

*The drift table's key* (lib/rd_drift.pl, `drift_key/4`). The table was
kept by a hash of the whole loaded model, so any edit made it again. It
is now kept by a hash of what it reads: the move patterns, the reactions
and site reactions whose initiator can be a mover's state, the helper
clauses their bodies reach, cell/1, character/2 and the clock
declarations, the cell type, the keys and the world. An edit to the
rate of a fire's burning (no mover initiates it) recompiles Pipeline in
49.6 s with the table from the cache. The ray's step, which a projectile
initiates, still remakes it, as it must.

What was tried and dropped: a lower bound on a pair merge's compressed
size. Relinking keeps each outcome's rate and the order of a row's
outcomes, so the classes of rows by their rates bound the compressed size
from below; on Pipeline that bound caught 8 of the 1,222 merges that
fail the cap, at nearly the cost of making them. The classes of the
components no link can start from are unchanged by relinking and bound
it too; that caught 14. The merges fail through the components a link
can start from, whose classes relinking shrinks. Taking the components
with the most values first, so that a failing merge passes the cap
sooner, saved nothing measurable.

What is left: the analysis, 79 s, is direction 0 (21 s, the r/5 clauses
and the representatives), the clauses that do not share, and the mapping
itself. Of the clauses that do not share, most have a case lowered to
code (the fights, the snake's head, the Bresenham projectile), whose
paths follow the source order of the helper clauses, which a relabeling
permutes; mapping a unit of code needs its paths put in that order. The
others read a derived key, carry a bond, or reach a helper the
relabeling does not keep (horizontal/1 and vertical/1 are two
predicates, which a quarter turn would have to exchange). Merging is
unchanged at 42 s. The code lowering's inference cap, the drift table's
per-proof limit and `run_bounded/3` still count inferences; the drift
table's proofs run in the tabled module, and a step count there needs
its own solver. The native stack overflow with a large cache in memory
was not reproduced this round.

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
