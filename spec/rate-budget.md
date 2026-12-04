# Rate budget: what a particle costs, and how to bound it

Spraying runners onto Pipeline (`models/games/pipeline.pl`) slows the game
a lot. This note measures where the time goes, says what each kernel can
certify about the rate of simulation, estimates how abundant and how
long-lived the fast particles are, and ranks what to do about it.

Tools written for it (no model or compiler changes):

* `tools/rate_budget.mjs`: real time, attempts, events and (with a
  `--profile` build) instructions per attempt, by board composition.
* `tools/fast_census.mjs`: per kind on a board, the clocked kernel's
  attempt rate (each cell at its class's bounds for its site's key value,
  site bound included), the rate the module's tables actually give at that
  key value, the rate the board's rules make the kind, its mean-field
  lifetime, and (`--worst`, `--corner`) the least exit hazard over all
  neighborhoods and a state's class rate for each key value.
* `Simulation.TIGHT_DIRECTIONS` in `runtime/rd_runtime.mjs`, written as an
  opt-in prototype: with r/6, a cell attempts at the sum of its direction
  bounds instead of deg times its alternative's bond bound. It is now the
  default (section 7); setting it false (`rate_budget.mjs --loose`) restores
  the older rate for comparison.

Recommendations 1 and 3 of section 6 are done; section 7 has what they
measured. Recommendation 4 is done as bounds per key value (section 8),
and 8 as site bounds per class (section 9). Sections 1 to 6 are the investigation as it was written, with the
older rate as "today".

All numbers are from one machine (Apple silicon laptop, Node 24) on the
level as `begin/0` draws it (24 x 24 cells, 576 sites), with a runner
joined as the player and no key held, measured over 2 s of physical time
after 0.5 s. Timings below about 0.06 real seconds per physical second
carry noise of about 0.03.

## 1. Where the cost goes

Pipeline declares `clock/3`, so it runs only on the clocked kernel:
`--kernel=uniformized` builds a byte-identical clocked module, and there
is no sum or direct kernel in it. The kernel gives each cell an
exponential attempt clock at its class's rate once its delay is over, and
thins each attempt against the class's bound. Two runners (the player and
the level's fighter) are on the board from the start.

Real seconds per physical second, by what was added to the level
(`node tools/rate_budget.mjs viewer/models/pipeline out/pipeline-prof`):

| added | N = 0 | 1 | 4 | 16 | 64 | attempts/s at 64 | mean instr/attempt |
|---|---|---|---|---|---|---|---|
| idle runners | 0.207 | 0.284 | 0.496 | 1.30 | 5.83 | 3.68e7 | 2,300 |
| fighters of the other faction | | 0.284 | 0.496 | 1.46 | 5.46 | 3.67e7 | 2,280 |
| lone snake heads | | 0.238 | 0.321 | 0.613 | 1.94 | 1.66e7 | 1,700 |
| flames | | 0.212 | 0.206 | 0.204 | 0.204 | 1.15e6 | 3,140 |
| fires (wood) | | 0.204 | 0.207 | 0.204 | 0.207 | 1.15e6 | 3,200 |
| rope units, no partners | | 0.204 | 0.205 | 0.204 | 0.214 | 1.18e6 | 3,130 |
| rope units, ports at floor | | 0.206 | 0.205 | 0.213 | 0.240 | 1.36e6 | 2,930 |
| impulses, thrown objects, steam, plasma, projectiles | | 0.203 to 0.217 at every N | | | | 1.15e6 | 3,150 |

![Real seconds per physical second against particles added](rate-budget-cost.svg)

The attempt rate grows with runners and the cost per attempt does not:

* Each idle runner adds 5.57e5 attempts per physical second and 0.088
  real seconds. The baseline's 1.15e6 attempts/s are almost all the two
  runners already there (2 x 5.66e5, plus 576 x 20 site attempts).
* Instructions per attempt stay at 1,700 to 3,200 on average (p99 3,900,
  maximum seen 4,019) against a certificate of 21,329: 11 to 15% of the
  worst case. The time per attempt stays at 120 to 180 ns, about 0.056 ns
  per counted instruction.
* Everything but characters is free at these counts. 64 flames add 0.0
  real seconds; they spend most of their life in their clock's delay.

The runner's attempt rate is its class rate deg x M_alt = 8 x 70,800 =
5.66e5 a second. Three things inflate it, each by a large factor:

1. **Directions.** M_alt bounds one bond without knowing its direction,
   so it adds up the clauses of every direction (70,800). The class's
   direction bounds are 27,000 (facing) and 15,000 for each other
   orthogonal direction and 0 on the diagonals, 72,000 in all, and the
   kernel already picks the bond in proportion to them. Attempting at
   their sum instead of deg x M_alt is exact (the codegen's own comment:
   "each outcome still fires with probability mean * rate, exactly while
   mean * sum B <= 1"); it is 7.9 times fewer attempts for a runner, 8 for a
   flame, 6.8 for a rope unit. With `TIGHT_DIRECTIONS` on, impulses left at
   t = 0.02 and 0.05 match exp(-30 t) as before (0.551 and 0.225 against
   0.549 and 0.223, n = 6,144, sd 0.006).
2. **Keys.** A bound holds every key indicator in [0, 1] at once: every
   arrow, d, o, g, t, u, q, f and chord, each at the beat rate of 600 (100
   x pace). A runner with no cursor on it has every key at 0. Its bound
   with every key off, the largest total over all neighbors in each
   direction (`--corner`), is 0.30 a second for an idle thief (an
   uncontrolled attack on its facing bond), 1.05 for a berserk fighter,
   0.68 for a poisoned thief; against 70,800. A lone snake head: 24
   against 32,400.
3. **Idleness.** A clocked cell attempts at its bound from the end of its
   delay until its state changes. The 100 x pace convention ("once a
   beat's delay is over, a clocked cell acts at a hundred times its pace")
   makes a cell that has something to do act about 1/100 of a beat after
   arming, so a walking runner or a flame is armed about 1% of the time. A
   cell with nothing it can do (an idle runner, a stalled head) never
   changes and stays armed for good, burning its full bound.

With directions tightened the level's baseline drops from 0.207 to 0.059
real seconds per physical second, and 64 added runners from 5.83 to 0.68;
each idle runner then costs 0.0096 real seconds (7.08e4 attempts). The
census of the level (`node tools/fast_census.mjs viewer/models/pipeline`)
puts the kernel at 1.13e6 attempts/s (1.55e5 tight) against 200 a second
the tables actually fire (the flame stepping): 0.018% of attempts do
anything.

## 2. What each kernel can certify

The certificate bounds instructions per attempt (tau_max = 21,329 here,
6,354 of it per-attempt overhead: the clock tree and sampling). Real time per physical second is
attempts per physical second times cost per attempt, so a rate bound needs
an attempt-rate bound.

* **Uniformized.** Attempts per physical second are |Lambda| deg M,
  independent of the board, so real time per physical second is at most
  |Lambda| deg M tau_max x (time per instruction): certified and
  composition-free. For Pipeline's level M = 53,772 per bond (set by the
  runner's and the tied snake head's key-gated outcomes, summed), so
  |Lambda| deg M = 576 x 8 x 53,772 = 2.5e8 attempts a second: about 40
  real seconds per physical second at the mean cost, 200 certified. Without
  characters the per-bond class maxima are doom 2,500 (100 / 0.04 s per
  phase), rope 1,404 (link_rate 300 and let_go 60 summed over clauses),
  fire 600, impulses 256, thrown objects 210, flames 200; with M = 2,500
  the level would still need about 2 real seconds per physical second at
  the mean cost, 10 certified.
* **Clocked.** Attempts per physical second are the sum over armed cells
  of their class rates. The certified bound is sum_i B(x_i) tau_max,
  which depends on composition: 1.35 real seconds per physical second for
  the level as drawn (1.13e6 x 21,329 x 0.056 ns), 0.19 with directions
  tightened; for a board of runners, |Lambda| x 5.66e5 attempts. A
  composition-free bound is the uniformized one with M = the largest
  class rate, no better.
* **Sum, direct.** The sum tree makes the clocked kernel's attempts at
  1.4 to 1.6 times the cost; the direct kernel makes one attempt per event
  (every draw fires) at 13 to 40 times a uniformized attempt. The direct
  kernel's attempt rate is the board's true event rate, which no static
  bound controls but which is what a game wants to pay for.

**"Clock everything at the slowest particle's pace."** In the uniformized
form this means choosing M so that the certified cost fits a real-time
budget: at 0.5 real seconds per physical second on this machine, 576 x 8 x
M x 14,975 (the attempt's worst case without the clock tree) x 0.056 ns
<= 0.5 gives M <= 130 per bond (775 at the measured mean cost). The paces
the game intends are within that: a runner steps 6 times a second, a pipe
rider 10, a flame 2, a pulse 60. What breaks it are the conventions that
stand in for "at once": the 100 x beat after every clock delay, link_rate
300, splice_link 3,000, gas_ignite 40, burst_end 40, fast 30 for
impulses and flights. A certified uniformized Pipeline needs those
expressed some other way (section 5). For the clocked kernel the same
policy is a cap on each class's rate, which would slow exactly the
particles the conventions are meant to make immediate.

## 3. Fast particles: abundance and lifetime

What a particle costs the clocked kernel is its class rate while armed,
not its actual rate. So the useful split is by how long a high bound lasts:

* the bound of each kind (sum of direction bounds; deg x M_alt in
  parentheses, what the kernel uses today),
* its least exit hazard over every neighborhood, h_min (`--worst`): for
  each direction, the neighbor among all 330,880 states that puts the
  least hazard on it, summed; pair rules only, so a site reaction
  (projectiles' 0.5 a second decay) adds to it,
* the attempts one creation costs at most, A = B / h_min (a clocked state
  attempts only after its delay),
* who can make it.

| kind | bound/s | clock | h_min/s | A per creation | made by |
|---|---|---|---|---|---|
| runner, idle `me` | 65,000 (514,000) | 1/6 s, shape 1000 | 0 | unbounded | spawn, tools |
| runner, shoved | about 65,000 | 1/10 s | 1,000 | 65 | wind, strong pushes |
| tied snake head `hd` | 13,800 median (106,000) | 1/6 s | 0 | unbounded | joining as the snake |
| lone head `lh` | 6,620 median, 32,400 max (38,400) | 1/6 s | 0 | unbounded | spawn, tools |
| pipe rider `pp`, `ph` | 1,000 (8,000) | 1/10 s | 0 (trapped) | 1 per cell ridden | walking into a pipe |
| doom phase | 2,500 (20,000) | 0.04 s, shape 10 | 2,500 | 1 per phase | death |
| rope unit with partners | 1,590 (10,800) | none | 0 | unbounded | coils, dropping, laying |
| fire | 600 (4,800) | 2 s, shape 10 | 600 | 1 | ignition |
| snake segment `sn` | 600 median (4,800) | tail only | 0 | unbounded | the snake growing |
| impulse `imp` | 106 to 256 (850 to 2,050) | none | 30 | 3.5 to 8.5 | pushes, wind, shoves |
| thrown object `fly` | 60 to 210 (720 to 1,680) | none | 30 a step | 7 a step, 3 steps | t |
| flame `m` | 200 (1,600) | 1/2 s | 0 | unbounded | scrolls, the level |
| flammable fixtures | 184 (368) | none | 0 | unbounded | the level |
| burst | 160 (560) | none | 40 | 4 | death throes |
| gas | 17 to 172 (192 to 416) | none | 13 (steam), 20 (plasma) | 4 to 9 | vents, boiling, breath |
| projectile `pj` | 24 to 60 (192 to 480) | none | 0.5 (site decay) | 120 | f |

The particles the user had in mind as engine hacks are transient-fast:
h_min > 0 and acting turns them into slow states, so each creation costs
a bounded number of attempts (1 to 120, eight times that with today's
direction factor), wherever it happens. They are made only by other
particles' outcomes (a push, a throw, an ignition, a death), so their
production rate is bounded by their producers' rates: impulses by pushes
and gusts, at most a beat's rate per pushing runner. A runner pushing a
crate every beat for a second makes 6 impulses, about 50 attempts; the
same runner standing idle makes 5.66e5.

The mean-field census follows production on a board as it stands. On a
32 x 32 arena with 20 flames among 60 crates and 60 wooden walls, 6 fume
vents, puddles, 20 dangling rope units, 4 runners and 2 lone heads, after
3 s (`--arena=32 --warm=3 --add=...`): fumes are made at 232 a second and
last 12 ms where they are made (the death clause at 9 a second, ignition
at 40 per burning neighbor), so the rules keep 2.7 cells of fumes in being,
about 500 attempts a second; fires are made at 6 a second and last 2 s, 12
cells, nearly all in their delay. The 3 runners still alive and the head in the same
arena make 1.9e6 of the board's 2.0e6 attempts a second while the tables
fire 115 times a second.

Classes, with what decides them:

* **Transient-fast** (h_min > 0, made only by rules): impulses, thrown
  objects, gas, bursts, fire and doom after their delays, shoved runners,
  projectiles. Their contribution is the production rate times A, bounded
  wherever they appear. A does not rest on the mean field: it uses h_min, a
  worst case over all neighborhoods; only the production rate is
  board-dependent, and it is bounded by the producers' own bounds.
* **Steady-fast** (h_min = 0): characters, linked rope, snake segments,
  flames, flammable fixtures. They cost their bound for as long as they
  stay put, and their counts are set by the level, by spawns and by the
  rules' conservation laws (rope units are conserved, a snake's segments
  are its length), not by a rate. Characters dominate: 65,000 to 70,800
  each (5.66e5 today) against 1,590 for a rope unit and 200 for a flame.
* **Placeable-fast**: whatever the tools can place. Pipeline declares no
  `palette/1` and has no `init/2`, and with more than 24 states the viewer
  then offers 6 random legal states and lets shift-click pick any state on
  the board (`runtime/rd_tools.mjs`). 196,608 of the 330,880 states are
  runners on foot, so most of the default palette is runners, and every
  steady-fast kind is placeable. At the default spray rate of 100 cells a
  wall-clock second, one second of spraying runners puts about 100 on the
  level: 9 real seconds per physical second today, 1 with directions
  tightened.

The existing mean-field closures (`rdmf.pl`, `tools/meanfield.py`) do not
reach Pipeline: its rates depend on time (day and night), it has site
reactions, which the pair approximation does not take, and it has
330,880 states. The census therefore works from the board as it is: the
pairs on it for production, and each new particle's actual neighbors for
its lifetime, with moves (the kind going to the partner's cell) not
counted as exits and chains through other fast states followed to depth 4.

## 4. Tool and viewer policies that keep the law local

Whatever a tool does, it acts between slices and leaves the reactions
alone, so none of these touch locality of the law (spec section G):

* **A palette for Pipeline.** `palette/1` limited to fixtures, floor,
  objects, liquids and gases (no `me`, `hd`, `lh`, `sn`, `pp`, `ph`)
  removes the user's case outright; characters come from `spawn/3`. The
  viewer's fallback for large Sigma (6 random states, mostly runners in
  Pipeline) could also leave out states whose class bound is above a
  threshold.
* **Cost-aware tools.** `model.json` already carries every class's bound,
  so the viewer knows what a placement adds to the attempt rate (B for a
  steady state; B / h_min per placement for a transient one). It can refuse
  a particle whose bound exceeds a per-placement limit, or charge a shared
  budget in attempts per second instead of cells, refunded when the board's
  measured rate falls. `supply/3` is the existing per-particle version of
  this, in cells.
* **A real-time budget in the viewer.** In game mode the viewer runs up to
  8 ticks a frame and drops the backlog when it falls behind
  (`viewer/viewer.mjs`, `frame`), so the game slows down and a frame can
  take 8 ticks: at 5.8 real seconds per physical second, 0.78 s a frame.
  Time-boxing the ticks (stop after about 12 ms, and split a tick into
  several `runUntil` slices so that one frame never runs long) keeps the
  page responsive at any load; trajectories do not depend on slicing. The
  HUD can show the slowdown factor (physical over wall time) so a player
  sees why.
* **Joining disables painting.** `tool_for/2` already names the tools a
  terminal may use by the state under its cursor; a game with no
  `tool_for/2` gets every tool, which is why spraying stays live while
  playing. A UI agent is handling the viewer side.

## 5. Engine options

Estimates are for the level with the player and one fighter, today 0.207
real seconds per physical second and 1.15e6 attempts.

* **Tight direction rates** (done, section 7). Attempts 1.15e6 to 1.83e5,
  measured 0.207 to 0.059; each idle runner 0.088 to 0.0096. A runtime
  change of a few lines, law-preserving; it changes trajectories under a
  given seed for every r/6 model with clocks or event kernels, so pinned
  tests may need new expectations. The compiler could instead store the
  rate in `model.json`.
* **Bounds at the no-cursor corner** (done in section 8, as bounds per key value). Tabulate each class's rate twice:
  with every indicator free (a cursor stands there) and with every key
  indicator 0 and idle 1 (no cursor). The kernel reads the cursor bit of
  the site's mask, which it already keeps for site corners. Idle
  characters drop to their idle bound (0.3 to 24 a second), the player
  keeps its full bound. On the level: 1.15e6 to about 6e5 attempts
  (8.4e4 with tight directions), and sprayed runners cost nothing until
  someone plays them. Indicators change only at tick boundaries, so the
  game layer must reschedule a cell's attempt clock when its mask changes,
  without restarting its delay (`touch` restarts it). A per-key split
  (bound = idle part + the sum over active keys of each key's part, the
  rate being linear in the indicators) would cut the player's bound from
  70,800 to roughly one key's outcomes.
* **Exact rates for armed cells** (the direct kernel's idea with delays).
  Schedule an armed clocked cell at its exact total rate, the sum of its
  pair totals, recomputed when a neighbor changes; a cell with total 0
  sleeps until a neighbor or its mask changes. Attempts become events:
  200 to a few thousand a second on the level instead of 1.15e6, at 13 to
  40 times a uniformized attempt each, well under a millisecond per
  physical second. It removes every kind of slack at once (keys,
  direction, neighbor-conditional rules such as rope linking, flammables'
  184 a second). It needs `pair_total` in clocked modules, neighbor
  wake-ups on every event (2 deg pair totals), and a new certificate per
  event.
* **Clocks that act at the end of the delay.** Let a delay end in one
  attempt that chooses among the enabled outcomes in proportion to their
  rates (the limit of the 100 x beat), falling back to the rates as written
  if none is enabled. Clocked kinds' bounds drop by 100 (runner beat 600 to
  6, doom 2,500 to 25, fire 600 to 6), and the uniformized M without
  characters would be set by rope linking (1,404) and impulses (256). A
  change to the law (spec section 3) and to every clocked model.
* **Immediate follow-ups for transient-fast particles** (the user's
  proposal: resolve an impulse, a link or a let-go as a second event right
  after the one that made it). On the clocked kernel it buys little:
  transient-fast kinds cost 1 to 120 attempts per creation and well under
  1% of today's attempts. It matters for a uniformized kernel, where they
  set M; there, giving them their own event channel is what the clocked
  kernel's per-class rates already do.
* **Per-class site bound.** Every cell attempts site reactions at the
  global site bound of 20 a second, rock and floor included: 11,520 of the
  level's attempts a second, about 2 ms per physical second. A bound per
  class (0 for classes with no site clause) removes it.

## 6. Recommendations, ranked

| rank | what | effort | payoff on Pipeline |
|---|---|---|---|
| 1 | Turn on tight direction rates in the clocked kernel (prototype in `rd_runtime.mjs`; then make it the default and update seed-pinned tests) | small: a few lines and test expectations | done (section 7): 6.9x on the bare level, 7.7x with 64 idle runners added |
| 2 | Give Pipeline a `palette/1` without characters, heads, segments or riders, and a `tool_for/2` that gives a playing terminal no tools; keep high-bound states out of the viewer's fallback palette | trivial (model metadata; `model.wasm` unchanged) | removes the reported case |
| 3 | Time-box game ticks in the viewer and show the slowdown factor | small | done (section 7): frames stay at the display's rate with 336 runners on the level, against 0.95 s a frame before |
| 4 | Class rates at the no-cursor corner, rescheduled at tick boundaries | medium: bound evaluation at a corner in the IR, a mask bit in the kernel's rate lookup, a reschedule entry point | done (section 8), as bounds per key value under latest-held keys: an idle runner from 1.36e5 to about 10 attempts a second, and 64 of them cost nothing measurable |
| 5 | Cost-aware tools: refuse or budget placements by class bound, from `model.json` | small to medium | bounds what any palette can add, for every model |
| 6 | Exact rates for armed clocked cells, with sleeping cells | large | attempts fall to events, about 1,000 times fewer on the level; ends the dependence on bound tightness |
| 7 | Clocks that act at the end of their delay | large, changes the law | bounds of clocked kinds / 100; the precondition for any certified uniformized clock |
| 8 | Per-class site bound | small | done (section 9): the level's bound load from 1.37e4 to 2.21e3 attempts a second, its site part from 1.15e4 to 20 |
| 9 | Fast-particle census as a compile-time report (`tools/fast_census.mjs` grown into `rdc --rates`): list steady-fast and placeable-fast kinds with their bounds and A for transient kinds | small to medium | tells a model author which states need a palette entry or a different rule; no runtime effect |

With 1 and 4 the reported scenario costs nothing until the sprayed runners
are played, and the certified bound sum_i B(x_i) tau_max becomes useful as
a tool budget: a viewer can refuse a placement that would push it past
real time. A composition-free certificate (the uniformized one) stays out
of reach for Pipeline until the "at once" conventions go (7), and even
then it bounds the level at M of a few hundred per bond.

## 7. Done: direction bounds by default, time-boxed ticks

**Direction bounds.** The clocked kernel attempts an r/6 cell at the sum of
its class's direction bounds, and so does the sum kernel, which made the
clocked kernel's attempts with a uniform direction and read its rate from
the same class table (it now takes the direction table too). Bond d is
chosen with probability B_d / sum B and an outcome of rate r fires with
probability r / B_d, so it fires at rate r, as before; each B_d is at most
M_alt, so no class attempts more often than it did. The uniformized kernel
offers every bond the global M, a maximum over pairs and directions that a
state's direction does not loosen, and the direct kernel keeps exact pair
totals; neither changed. `tests/test_directions.mjs` checks every class's
rate, the law (counts by row and column at t agree between the clocked
kernel at either rate and, in switching modules, the clocked and sum
kernels against uniformized, on directional walkers, walkers beside site
reactions, Moore walkers, hex swimmers, sand and delayed walkers), and
Pipeline's impulses against exp(-30 t) at either rate (0.543 and 0.225
with direction bounds, 0.546 and 0.220 with the older rate, against 0.549
and 0.223, n = 12,288).

Real seconds per physical second on the level, before (`--loose`) and
after, measured as in section 1 (the first measurement of a process runs
about 0.03 s slow while V8 warms up; the bare level is the steady value):

| added | N = 0 | 1 | 4 | 16 | 64 | attempts/s at 64 |
|---|---|---|---|---|---|---|
| idle runners, before | 0.207 | 0.294 | 0.499 | 1.33 | 5.33 | 3.68e7 |
| idle runners, after | 0.030 | 0.057 | 0.067 | 0.171 | 0.696 | 4.71e6 |
| fighters, before | | 0.291 | 0.492 | 1.48 | 5.34 | 3.67e7 |
| fighters, after | | 0.039 | 0.073 | 0.181 | 0.684 | 4.71e6 |
| lone snake heads, before | | 0.243 | 0.627 | 0.603 | 2.02 | 1.66e7 |
| lone snake heads, after | | 0.033 | 0.044 | 0.083 | 0.263 | 2.22e6 |
| flames, fires, rope, impulses, gas, projectiles, before | | 0.203 to 0.244 at every N | | | | 1.15e6 to 1.36e6 |
| the same, after | | 0.029 to 0.045 at every N | | | | 1.83e5 to 2.17e5 |

The bare level makes 1.83e5 attempts a second instead of 1.15e6, and an
idle runner adds 7.07e4 instead of 5.57e5 (0.0104 real seconds instead of
0.080). Instructions per attempt are unchanged (2,300 at 64 runners, 3,010
on the bare level against 3,150). A sprayed runner still costs its full
bound for as long as it stays idle; recommendation 4 is what removes that.

**Time-boxed ticks.** The viewer and the sandbox give game ticks at most 70%
of the display's frame interval (12 ms at 60 Hz). On a clocked or switching
module a tick that runs out of time stops its simulation at a time inside
the slice and goes on in the next frame (`Game.tickWithin`, the tick loop
as a generator); input waits for the next tick, as it does between ticks,
and `runUntil` stops exactly where it is asked to, so the game does not
depend on where frames cut it (`tests/test_snake.mjs` plays 260 ticks, each
given a deadline already passed, so that they run in some thousands of
pieces, and gets the board whole ticks give). The HUD shows
`speed 0.40x` while the game runs below 0.95 of real time. In headless
Chrome (30 frames a second) on the level with runners written onto it:

| runners added | frame interval before (median, max) | after | game speed before | after |
|---|---|---|---|---|
| 0 | 33 ms, 33 ms | 33 ms, 33 ms | 1.00 | 1.00 |
| 16 | 233 ms, 267 ms | 33 ms, 33 ms | 0.55 | 0.99 |
| 80 | 817 ms, 817 ms | 33 ms, 33 ms | 0.16 | 0.40 |
| 336 | 950 ms, 967 ms | 33 ms, 50 ms | 0.14 | 0.34 |

## 8. Done: bounds per key value (latest-held keys)

`key(K, G)` now means that K is the latest key the cursor's terminal holds
(spec section H): a cursor's key state is one value, the latest active
key (releasing it makes the one before it latest again), and `key(K, G)`
is G = [that key is K]. So a site has a key value v: 0 with no cursor, 1
with a cursor and no key, k + 2 with key k latest, 14 values in Pipeline
(12 keys). Every bound that reads indicators is taken for each value: an
outcome's mass in a table is its rate's bound at v (a table of each rate
expression's bound per value), a row keeps a total for each class of
values its unit tells apart, a unit of code keeps its bound per value,
M is the largest over the values, and each clock class has a bound and
direction bounds per value. The clocked kernel gives each class a record
per value and attempts a cell at its class's bound for its site's value.
When the value of a mask changes between slices, or when a reaction takes
a cursor off its target, the cell is rescheduled: an armed cell draws a
fresh exponential wait at the new rate, which is exact because the rest
of the old wait is exponential and independent of the past, and a cell in
its clock's delay keeps the delay. The older meaning, every key an
indicator of its own, stays behind `compile_option(keys(independent))`.

Pipeline's idle thief, `me(k(thief,none,none,none),8,6,1,0,none)`,
attempts its bonds at these rates (the sum of its direction bounds):

| key value | no cursor | a cursor, no key | right held | independent keys |
|---|---|---|---|---|
| attempts a second | 9.3 | 1.1 | 19,981 | 136,741 |

M stays at 77,806 (set by outcomes that read no key), and a runner holding
an arrow steps six times a second as before (11.2 steps in 2 s against
11.1 with independent keys, `tests/test_latest_keys.mjs`).

The level with N idle runners written onto it (`node tools/rate_budget.mjs
out/pipeline --kinds=runner`, the level as `begin/0` draws it, 48 x 48
cells, the player joined with no key held, 5 s measured after 0.5 s; one
machine, measured one build after the other), before (independent keys:
the build at the merge base, which `--keys=independent` reproduces) and
after:

| N idle runners | 0 | 1 | 4 | 16 | 64 |
|---|---|---|---|---|---|
| real s per physical s, before | 0.137 | 0.193 | 0.161 | 0.367 | 1.367 |
| real s per physical s, after | 0.0057 | 0.0054 | 0.0063 | 0.0056 | 0.0052 |
| attempts per physical s, before | 3.22e5 | 4.59e5 | 8.64e5 | 2.50e6 | 9.02e6 |
| attempts per physical s, after | 4.55e4 | 4.55e4 | 4.55e4 | 4.55e4 | 4.55e4 |

(Section 9 corrects this table: on the clocked kernel its attempts rows,
and the 4.55e4 below, count cells times slices, not attempts, and the
level is 24 x 24.)

Each idle runner added 1.36e5 attempts a second before and adds about
10 now (its bound with no cursor, 9.5 a second measured as the bound
load's growth from 0 to 64 runners); the player, a cursor with no key,
attempts at 1.1 a second until a key is pressed. Real time per physical
second falls 24 times on the bare level and 260 times with 64 runners, and
no longer grows with them. The level's 4.55e4 attempts a second are now
nearly all site attempts (2,304 cells at the global site bound of 20 a
second, while the bonds' bounds add up to 2.2e3), which recommendation 8
would remove.

`model.wasm` grows from 8.37 MB to 8.83 MB (table bytes 4.16 MB to 5.74 MB:
the row totals of units that read indicators, one per class of key values
the unit's rows tell apart, three for most; the bound of each rate
expression for each value), and the worst case per attempt falls from
70,524 to 62,536 instructions. A compile takes 14 minutes 37 seconds
against 12 minutes 28 seconds for the independent build (the bounds per
key value of the units of code, in plan_units, and the clock classes per
value, refine_clocks 72 s).

## 9. Done: per-class site bounds, taps that cannot act, attempts counted

**Site bounds per class.** Under the clocked kernel a cell attempts its
site at its clock class's site bound for its site's key value, beside its
bonds' bound, where every cell used to take the module's largest row
total, 20 a second in Pipeline (the sky turning with the day). A class's
site bound is the largest row total over the site classes its states can
be in, at every neighbor count and, with latest-held keys, at the corner
of the indicators that the key value sets; the site classes' fields are
offered to the clock classes' refinement before the rules' ranges, so that
fixed rock and the fixed sky land in different classes. The law does not
change: a site attempt at rate M_s fires outcome c with probability
s_c / M_s, so c fires at rate s_c for any M_s at least the cell's total
site rate, and each class's bound is one (`tests/test_site_bounds.mjs`
checks every site row of sampled states against its class's bound for
every key value, and counts at a time against the module's one bound and,
in switching modules, the uniformized and direct kernels; an auto clock
mean keeps the module's bound, since the delay is part of the law). In
Pipeline 188 of 2,177 classes (1,640 before) have a site bound: the sky
20, burning snake segments 0.8, projectiles 0.5, puddles 0.2 or 0.1, mud
0.023; rock, floor, runners and everything else 0. Pipeline's site rates
read no key, so each class's bound is the same at every key value. (The
sky cells were removed on 2026-12-03, when lights could follow a time
function, and with them the site rate of 20 a second.)

**Attempts counted.** `tools/rate_budget.mjs` counted attempts as
`Simulation.attempts`, which the event kernels' `run(n)` advances by n,
the most a slice may take, however few it does; so on the clocked kernel
the column was cells times slices, 4.55e4 a second on the level in section
8 whatever the board. The tool now takes attempts from the profiling
build, which counts each attempt, on the same trajectory, and prints none
without it. The level as `begin/0` draws it is 24 x 24 (576 cells), not 48
x 48 as section 8 says. Its attempts with the module's site bound were
1.33e4 a second, 1.15e4 of them site attempts (576 x 20), as the bound
load says.

The level with N idle runners written onto it, as in section 8 (5 s
measured after 0.5 s; `node tools/rate_budget.mjs out/pipeline
out/pipeline-prof --kinds=runner --secs=5`), before (the build at the
merge base) and after:

| N idle runners | 0 | 1 | 4 | 16 | 64 |
|---|---|---|---|---|---|
| attempts per physical s, before | 1.33e4 | 1.33e4 | 1.33e4 | 1.35e4 | 1.39e4 |
| attempts per physical s, after | 1.82e3 | 1.84e3 | 1.86e3 | 2.00e3 | 2.45e3 |
| bound load (all cells armed), before | 1.37e4 | 1.37e4 | 1.37e4 | 1.39e4 | 1.43e4 |
| bound load, after | 2.21e3 | 2.22e3 | 2.25e3 | 2.36e3 | 2.81e3 |
| real s per physical s, before | 0.0052 | 0.0053 | 0.0054 | 0.0054 | 0.0054 |
| real s per physical s, after | 0.0034 | 0.0034 | 0.0036 | 0.0034 | 0.0031 |

(Real time: the mean of two runs of 10 s each, the builds taken in turn,
without the profiling build; other compiles ran on the machine meanwhile.)
The site part of the bound load falls from 1.15e4 to 20 a second (the one
sky cell), and attempts fall 7.3 times on the bare level. Real time falls
1.6 times, from 5.3 ms to 3.4 ms per physical second: the 1.15e4 site
attempts took about 2 ms, and what is left is mostly the game layer's
ticks (60 a second, each with its masks, cursors and meters) rather than
the kernel's 1.8e3 attempts. Each idle runner adds about 10 attempts a
second (its bound with no cursor, 9.3), as in section 8.

**Taps that cannot act.** A tap latches its key for `key_latch/2` (0.4 s in
Pipeline), and under latest-held keys a latched tap is the cell's key
value, so a tap over a held arrow took the arrow's place until the tap was
processed or expired: g tapped with nothing to take stopped a walking
runner for 0.4 s, 34 ticks between steps against 10. The game layer now
drops a latch that cannot act: at the start of each slice, if the latest
key is latest by its latch alone and no outcome of the cell's bonds has a
higher rate with it latest than with no key (enumerated through the
module's `set_site`, which points the rates' indicators at a site), the
latch goes as if it had expired. The tap's rule is enumerated with the
board as it stands, so a tap that can fire still waits for the cell's beat
(the runner in its clock's delay takes it on arming), and one that cannot
fire costs at most the tick it is pressed in, during which the key is held.
Masks change only between slices, so the law within a slice is the one
before. A model whose site reactions read keys keeps the plain latch,
since site rates are not enumerated.

## Reproducing

```sh
swipl rdc.pl -- models/games/pipeline.pl out/pipeline-prof --profile   # 15 min
node tools/rate_budget.mjs viewer/models/pipeline out/pipeline-prof --secs=2 [--loose] [--global-site] [--json=F]
node tools/rate_budget.mjs viewer/models/pipeline --arena=48 --kinds=runner --counts=0,16,64
swipl rdc.pl -- models/games/pipeline.pl out/pipeline-indep --keys=independent   # the older meaning of key/2
node tools/rate_budget.mjs out/pipeline-indep --kinds=runner --secs=5   # (and out/pipeline: section 8)
node tools/rate_budget.mjs viewer/models/pipeline out/pipeline-prof --kinds=runner --secs=5   # section 9
node tools/fast_census.mjs viewer/models/pipeline [--add=runner:16] [--global-site]
node tools/fast_census.mjs viewer/models/pipeline '--corner=me(k(thief,none,none,none),8,6,1,0,none);fixed(window)'
# (--worst lists every state: models of at most 10^6 states, not Pipeline now)
```
