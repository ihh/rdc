# rdc: a Prolog-to-WebAssembly compiler for stochastic lattice reactions

`rdc` compiles a pure Prolog description of a reaction-diffusion cellular
automaton (legal cell states in `cell/1`, local reactions written
`A + B => C + D @ Rate`) into a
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

The language, the worlds, the statistical law every implementation must
sample, and the cost model are defined on one page in
[`spec/rdc-spec.pdf`](spec/rdc-spec.pdf) (source `spec/rdc-spec.tex`).

## Results on the bundled models

| Model | Legal states | Ordered state pairs | Residual cases | Units after merging | Table bytes | Compile time | Worst case (instrs/attempt) | Throughput |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `rps.pl` (rock-paper-scissors) | 4 | 16 | 5 | 2 | 2,704 | 0.2 s | 342 | 40 M attempts/s |
| `cavern_tiny.pl` | 129 | 16,641 | 13 | 4 | 25,072 | 0.3 s | 432 | 51 M attempts/s |
| `cavern_large.pl` | 263,680 | 6.95 × 10^10 | 21 | 15 | 47,968 | 1.2 s | 534 | 41 M attempts/s |

Without unfolding, `cavern_large` needs 1,048,717 table entries and 131 s to
compile; unfolding brings that to 909 entries in 0.6 s before merging.
Merging and class compression then trade memory against instructions (see
"The storage/work curve" below). Each attempt's worst case is the rule part
(159, 249 and 351 instructions) plus a fixed 183 for bond choice, two RNG
draws and the update. These figures are for mean steps, the default for
constant-rate models. Batches of 64 attempts with Gamma-distributed lengths
(`--epoch-batch=64`, see "Attempt epochs" below) keep board-wide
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

## The language

A model is an ordinary Prolog file. Nothing in it is executed until every
clause has been checked; directives are rejected.

* `cell(T)` defines the finite set of legal cell states (ground terms of any shape).
* `A + B => C + D @ Rate :- Body.` is a reaction: an ordered neighbor pair in
  states `(A,B)` changes atomically to `(C,D)` with hazard `Rate`. `Rate` may be
  a number, an arithmetic expression over body variables, or an atom `N`
  looked up as `rate(N, R)`. "Writing reactions" below gives the full syntax.
* `A + B => C + D @ Rate :- dir(Dir), Body.` is a reaction on the bonds in
  direction `Dir` only, with hazard `Rate` on each: a cell acts toward its
  heading, or falls faster than it slides. See "Worlds and directions" below.
* `A => C @ Rate :- Body.` is a site reaction: a single cell changes from A to
  C. See "Site reactions" below.
* `clock(Cell, Shape)` or `clock(Cell, Shape, Mean)` (optional) gives cells a
  gamma-distributed waiting time between attempts. See "Per-cell clocks" below.
* `color(Cell, Color)` (optional) gives the viewer's color for a state:
  `'#rrggbb'` or `rgb(R,G,B)`, first matching clause wins. It is compiled like
  a one-cell rule, tabulated over only the fields its body reads.
* `init(Cell, Weight)` (optional, finite and ground) weights random initial states.
* `palette/1`, `tool/2`, `tool_radius/4`, `tool_rate/4`, `overwrites/2`, `supply/3`
  (optional) control the viewer's painting tools. See "Painting tools" below.
* Any other predicates are helpers. They may be recursive (every user predicate
  is tabled, so left recursion over finite domains terminates) and may use
  stratified negation `\+ G` on ground goals.
* Allowed builtins: control (`,` `;` `->` `\+`), unification and term
  comparison, `is` and arithmetic comparison, `between/3`, `succ/2`, `plus/3`,
  `member/2`, `memberchk/2`, `nth0/3`, `nth1/3`, `sum_list/2`, `max_list/2`,
  `min_list/2`, type tests, `functor/3`, `arg/3`, `=../2`. Anything else (assert,
  I/O, cut) is rejected.

### Writing reactions

A model file is read with two operators of its own: `@` (priority 550, xfx)
gives the rate, and `=>` (priority 1150, xfx, just below `:-`) is the
reaction arrow. A reaction takes one of five forms:

```prolog
A => C @ R.                      % a site reaction: one cell, A to C
A => C @ R :- Body.              % with conditions
A => C :- Body.                  % the rate given by rate(R) somewhere in Body
A + B => C + D @ R.              % a pair reaction, in every direction
A + B => C + D @ R :- Body.      % with conditions; dir(Dir) in Body names the direction
```

The rate is stated exactly once, either as `@ R` or as `rate(R)` in the body;
`rate(R)` may appear in any branch of a disjunction, so each branch can set
its own rate.

A pair reaction without `dir/1` applies in every direction at the same rate.
With `dir(Dir)` as a top-level goal of its body (at most once) it applies on
the bonds in direction Dir, where Dir may be a constant or bound by the body. A
pair reaction that uses `carry/2` but names no direction gets one
implicitly, since a carry needs the direction to place the neighbor, so
`dir(_)` is never needed. The other qualifiers are body goals too: a pair
reaction may use `dir/1` and `carry/2`; a site reaction may use `tally/2`,
and `carry/2` on home ports only (`carry(home:P, home:Q)`). A carry names
the other cell's port as `neighbor:P` (`neighbour:P` is still accepted).

A reaction may also let go of a bond politely: `release(home:P)` (or
`release(home:P/in)`, `release(home:P/out)`) sets the cell's port to `null`
and, in the same event, the partner's port that pointed back;
`release(home)` lets go of every port the cell has, and a pair reaction may
release either cell's (`release(neighbor)`, `release(neighbor:P)`). A
monomer that decays with `m(_, _) => empty @ 0.02 :- release(home:b).`
leaves no dangling port (`models/test/decay_release.pl`; without the
release its partners keep dangling ports until they next move). A release
is best effort: a partner whose new state `cell/1` rules out, or that is
the pair's other cell (whose new state the outcome gives), keeps its port,
and the event goes ahead. The fix-ups run when the outcome fires (in a site
attempt, an outcome's new state carries the index of its fix-up program).
So a site reaction may count and release at once: `m(_, _) => empty @ 0.5 :- tally(m(_, _), N), N >= 4,
release(home:b).` removes a crowded monomer and lets go of its bonds
(`models/test/crowded_release.pl`). A port that cannot hold `null` at all
(a field whose states all hold a direction, such as Pipeline's snake head)
is left as it is too: its null encoding is marked invalid, where it used to
take the field's value in the first legal state, so a release could turn
such a port to direction 0.

The arrow forms are surface syntax for the clauses `r(A, C, R)` (a site
reaction), `r(A, B, C, D, R)` (a pair reaction in every direction) and
`r(A, B, C, D, R, Dir)` (a pair reaction with `dir(Dir)`). Those forms remain
valid, the explanations below sometimes use them as notation, and the
models under `models/test/` are still written with them. A plain Prolog
reader rejects every arrow form (the `@` is undeclared, or `=>` and `:-`
share a priority), so no reaction can be misread as an SWI-Prolog
single-sided unification rule (`Head => Body`).

`tools/convert_reactions.pl` rewrites a model's `r/3`, `r/5` and `r/6`
clauses in the arrow syntax, in place, keeping comments and layout:

    swipl tools/convert_reactions.pl -- FILE...

### Reserved names

A model may not define these predicates; the loader rejects a clause for
one (`reserved_predicate`, `redefines_world_predicate`,
`redefines_builtin`).

- **Reaction forms** (rewritten from the arrow syntax): `r/3`, `r/5`,
  `r/6`.
- **The world's predicates**: `direction/1`, `num_dirs/1`, `offset/2`, and
  any predicate the world file defines or exports (`neighbors/1` is the
  world's own declaration).
- **Built-in goals**, which bodies call but no model defines:
  - in reactions: `swap/0`, `carry/2`, `release/1`, `remove/1`,
    `reset_clock/1`, `gain/2`, `all_gain/2`, `tally/2`, `key/2`,
    `idle/1`, `dir/1`, `rate/1`, `time/1`, `basis/2` (generated from
    `time_basis/3`);
  - in scripts (`begin/0`, `happen/3`, `paint/3`): `write/3`, `place/3`,
    `remove_cursor/1`, `respawn/4`, `press/2`, `release/2`, `store/2`,
    `recall/2`, `restart/0`, `spray/6`, `gain/3`, `say/1`, `pause/1`,
    `finish/1`, `read/3`, `self/1`, `locate/3`, `removed/1`,
    `cursor_at/3`, `measure/3`, `count_type/2`, `terminal/1`, `route/6,7`,
    `random_between/3`, `random_member/2`.
- **SWI-Prolog's built-in predicates** (`member/2`, `between/3`, ...): a
  model may call the whitelisted ones but redefine none.
- **Names beginning `$rd_`**, which the loader uses internally.

These are not reserved but are read by the compiler with fixed meanings,
so a model defines them only for that purpose: `cell/1`, `color/2`,
`init/2`, `clock/2`, `clock/3`, `bond_dir/4`, `bond_type/2`,
`bond_compatible/2`, `time_basis/3`, `update_hood/6`, `world/1`, `icon/3`,
and the game layer's declarations (`character/2`, `spawn/3`, `view/2`,
`sight/2`, `remember/1`, `transparent/1`, `light/3`, `light/4`, `ambient_light/1`, `meter/2`, `show/4`,
`tool_for/2`, `may_be_unresponsive/1`, `remove_cursor_if_unresponsive/0`,
`key_code/2`, `key_latch/2`, `key_repeat/3`, `drive/3`, `reward/2`,
`policy_value/2`, `learn/2`, `agents/2`, `spectators/1`, `world_size/2`,
`bond_style/2`, `begin/0`, `happen/3`, `paint/3`).

### Stochastic semantics

For an ordered pair `(A,B)`:

    Q[(A,B) -> (C,D)] = sum over reaction clauses k of rate_k(A,B,C,D)

Within one clause the answers `{(C,D,Rate)}` of the body form a set: several
proofs of the same outcome are one event channel, not several. Separate clauses
add. A clause that gives one `(C,D)` two different rates is rejected. Identity
outcomes are null events. Every oriented bond is a proposal site, so a rule that
ignores `B` (for example `A + B => empty + B @ 0.02`) fires at 0.02 per bond, and a
site of degree k loses its occupant at 0.02k.

### Site reactions

`A => C @ Rate :- Body` (the clause `r(A, C, Rate) :- Body`) changes a single cell from A to C. Its body may call
`tally(Pattern, N)`: N is the number of the cell's neighbors whose state
matches Pattern, so the rate can be any function of the cell's state and that
count. Asynchronous Life (`models/test/life.pl`, Moore world) and the Ising
ferromagnet under Glauber dynamics (`models/test/ising.pl`):

```prolog
dead => alive @ 1.0 :- tally(alive, 3).
alive => dead @ 1.0 :- tally(alive, N), ( N < 2 ; N > 3 ).

up => down @ R :- tally(up, U), num_dirs(K), beta(B), H is 2 * U - K, R is 1 / (1 + exp(2 * B * H)).
down => up @ R :- tally(up, U), num_dirs(K), beta(B), H is 2 * U - K, R is 1 / (1 + exp(-2 * B * H)).
```

A count runs from 0 to k, so the compiler tabulates each site reaction over
every site class and every count (`lib/rd_site.pl`). A state's class is its
top-level alternative and the values of the fields some site reaction for
that alternative reads (a field its pattern tests, or one its body or rate
uses); the other fields are left open, and an outcome copies them from the
old state. `s(a, I, O) => s(g, I, O)` keys on the base and copies the two
ports, so wide states keep small tables: in
`models/test/rna_decay.pl` (21-bit states) bases decay with `release` and
mutate with their ports copied (`tests/test_rna.mjs`). A neighbor's
increment of the row index is keyed the same way, on the fields the tallied
patterns test. Two kernels run them,
and the runtime chooses between them as for other models. The direct kernel
keeps each cell's site rate (its row's total) beside its bond totals, and
after an event recomputes it for the changed cells and their neighbors,
whose counts may have changed; past a cell's bonds, a draw is a site event.
It pays where most cells have rate 0. The uniformized kernel: each bond's attempts also carry its site's, at Ms / k (Ms the
largest row total), and a draw past the pair bound is a site attempt, which
counts the neighbors through a table of increments per neighbor class (unrolled, so
the certificate counts it: 744 instructions per attempt for Life, 492 for
Ising) and walks the row for that class and its counts. A model may tally up
to three patterns (`models/test/tally2.pl` tallies two), so a row is a class
and a count for each. `tests/test_tally.mjs` checks the
kernel against independent Gillespie simulations of asynchronous Life and of
the two-pattern model, and Ising ordered at beta 0.7 (magnetization 0.98)
and disordered at beta 0.25. The mean-field export (`rdmf.pl`,
`tools/meanfield.py`) includes them: a row (A, counts n) -> C at rate R adds
R p_A P(n), with P(n) the multinomial chance that k independent neighbors
give those counts; Ising's stable fixed point matches the binomial balance,
and a rate linear in the count gives the pair rule's mean field
(`tests/test_meanfield.py`). The pair approximation does not include them.
`tests/test_tally.mjs` runs the Gillespie comparisons under both kernels.
For now site reactions have no effects but bond fix-ups and no direction
weights, and the sum kernel does not run them. On a state of more than 32
bits an outcome's program bits are stored apart from its code (see "Wide
cells and the cell layout"), and a spike basis is limited to 32 bits. A site rate may follow the time through declared basis functions
(`time_basis/3`, other than a spike basis, below): it is stored as its
bound over all t and thinned when chosen, so a day and night cycle on
growth (`a => b @ R :- basis(day, G), R = 0.4 * G`) runs exactly, on the
uniformized kernel, or on the clocked kernel when the model declares clocks
(`models/test/site_daily.pl`, `models/test/site_daily_clocked.pl`;
`tests/test_clock.mjs` checks both against the closed form). Such models,
and those with time-dependent pair rates alongside site reactions, are
thinned (no harmonic, piecewise-linear or basis mode) and never use the
direct kernel. A declared clock's shape and mean may not read a basis
function (`clock_depends_on_time_basis`): a gamma delay scaled by the time
of day is exact only for clocks much faster than the day, so time enters
through the rates of the reactions an armed cell runs. The clocked kernel does: a cell attempts at its bonds'
total bound plus M_s, its clock class's site bound for its site's key
value, a share M_s / (that total + M_s) of the attempts being site attempts
(walked as in the uniformized kernel, with u' on [0, M_s)), and a site
reaction from a state with a declared clock waits for the delay like any
other rate (`models/test/clocked_site.pl`; `models/test/clocked_release.pl`
releases bonds from a clocked chain; `tests/test_clock.mjs`, and
`tests/test_tally.mjs` checks the clocked kernel against Gillespie). A
class's site bound is the largest row total over the site classes its
states can be in (each neighbor count, and with latest-held keys the
corner of the indicators that the key value sets), so a class whose states
have no site reaction attempts none: Pipeline's rock, floor and runners
attempt no site at all, where every cell used to attempt at the module's
largest total, 20 a second. The site classes' fields are offered to the
clock classes' refinement before the rules' (within its budget of keys),
so that a field a site reaction reads tells classes apart. Any bound at
least a cell's total site rate gives each outcome its rate (a site attempt
at rate M_s fires outcome c with probability s_c / M_s), so the law does
not change; an auto clock mean (`clock/2`) keeps the module's largest, as
it is part of the law. `tests/test_site_bounds.mjs` checks every site row
against its clock class's bound for each key value, the runtime's rates,
and counts at a time with per-class bounds against the module's one bound
(`Simulation.CLASS_SITE_BOUNDS = false`) and, in switching modules,
against the uniformized and direct kernels (`models/test/site_classes.pl`,
with rock, moss, lamps lit by a key and a walker; clocked_site,
site_daily_clocked, heading_site and the wide wide_clocked);
`tests/test_rates.mjs` checks the site rows as well.
Synchronous updates use the time-basis notation. A spike basis,
`time_basis(Name, T, spike(Period))`, is a train of unit spikes at the
multiples of Period, and a site reaction's rate may be linear in it:
`R = A + C * G` with `basis(Name, G)`. A acts at any time, as usual; C acts
at each spike, on every cell at once, from the board as it was just before
the spike. A cell whose coefficients total S moves with probability
1 - exp(-S), to an outcome chosen in proportion to its coefficient, and an
infinite coefficient makes the move certain. This is the limit of
narrower and narrower pulses together with a delay before each write takes
effect, the pulse vanishing faster than the delay (spec, section 3): every
firing in the pulse then reads the board from before it. With the order of
the limits reversed, writes land within the pulse and later firings see
earlier ones, which is random sequential updating. Spikes apply to site
reactions only, since each writes just its own cell. Asynchronous Life with
`R = inf * G` is classic Life (`models/test/life_sync.pl`, identical
generation by generation to a plain implementation), finite coefficients give
synchronous probabilistic automata, and a rate such as `0.1 + 0.5 * G` mixes
the two (`models/test/spike_mix.pl`; both in `tests/test_tally.mjs`):

```prolog
time_basis(generation, _, spike(1)).
dead => alive @ R :- tally(alive, 3), basis(generation, G), R = inf * G.
alive => dead @ R :- tally(alive, N), ( N < 2 ; N > 3 ), basis(generation, G), R = inf * G.
```

The kernel builds the next board in scratch memory (`sweep`, exported by
modules with a spike basis), and the runtime calls it at each spike;
event-driven kernels then rebuild their trees. The mean field leaves spikes
out.

### Neighborhood rules

`update_hood(A, Bs, C, Ds, Rate, [])` is the general form every reaction
is a case of (spec, "Neighborhood rules"): a cell in state A whose
neighbors hold Bs (a list in direction order) becomes C while they become
Ds, at Rate. It is tabulated by brute force over every neighborhood,
|S|^(k+1) rows (at most 2^20, states of at most 16 bits), and runs only on
the uniformized kernel: a share Mh / k of each bond's attempts, past the
pair and site shares, reads the k neighbors, finds the row and writes the
cell and its neighbors when an outcome is chosen (`lib/rd_hood.pl`,
`hood_body` in `lib/rd_codegen.pl`). The compiler warns that it is not
optimized. With bonds a rule sees the neighborhood repaired: a port of the
cell that points at a neighbor not pointing back holds null, as does a
neighbor's port pointing at the cell when the cell does not point back, so
the rule binds as if those ports had been null all along.

```prolog
update_hood(a, Bs, empty, Ds, 1.0, []) :- nth0(D, Bs, empty), replace(D, Bs, a, Ds).
update_hood(empty, Bs, a, Ds, 0.5, []) :-
    member(D-E, [0-2, 1-3]), nth0(D, Bs, b), nth0(E, Bs, b),
    replace(D, Bs, empty, Ds1), replace(E, Ds1, empty, Ds).
```

In `models/test/hood.pl` the first rule is diffusion, as the pair rule
`a + empty => empty + a @ 1` would give it, and the second reads three
cells and writes three, which no pair rule can: an empty cell between two
b's takes them both and becomes an a. `tests/test_hood.mjs` checks the
diffusion's mean squared displacement (7.72 at t = 2 against 4t = 8) and
that b's are lost exactly two for each a made. The mean field leaves
neighborhood rules out.

### Particles with a heading, and liquids

Photons (`models/test/photons.pl`, Moore world) travel in a straight line
with asynchronous steps, `ph(D)` stepping into the empty cell in its
direction. Meeting a wall it stalls, `stall(D)`, and scans the obstacle
with two pair reactions, the cells on either side of the blocked direction
(D -/+ 1 for a diagonal heading, its orthogonal components; D -/+ 2 for an
orthogonal one): a wall on one side only turns it by two directions away
from that side, a wall on both or neither (a corner, a lone wall cell)
reverses it. `tests/test_photons.mjs` checks seven bounces against
reflection (a ceiling, a side wall, a corner, a lone cell, a flat wall and
both staircases) and 30 photons in a box with a diagonal mirror over 1,500
sweeps.

Bresenham line-followers (`models/test/bresenham.pl`, Moore world) add the
slopes 1:2 and 2:1 by cycling through a program of two single steps.
`bl(go, A, T)` steps in direction A next, and T (0, 1 or 7 eighths of a
turn clockwise) leads to the step after; a move becomes
`bl(go, A + T, -T)`. T = 0 goes straight, and the other two alternate an
orthogonal and a diagonal step (east, north-east, east, ...), which gives
8 + 2 * 8 = 24 programs. A bounce reflects the whole program and keeps
its phase: the blocked step is replaced by its mirror image and taken
next. Blocked on an orthogonal step, the stepper negates that component of
both steps at once. Blocked on a diagonal step, it stalls and scans the
step's two orthogonal components as a photon does: something on one side
only is a surface along the other, and it negates the component across
it; something on both or neither reverses both components. Reflections
keep adjacent directions adjacent, so a bounce stays within the 24
programs. A staircase reflects a stepper as a flat wall or a corner would,
where a photon turns through 90 degrees. `tests/test_bresenham.mjs` follows
each program for 24 moves in open space, checks 15 bounces in all 8
orientations of the square (120 in all, a slope stepper meeting a wall on
either step of its cycle among them), and runs 40 steppers in a box with
bars, a staircase and a lone cell for 1,500 sweeps, in which they are
conserved, stay out of the walls and take all 24 programs.

A liquid (`models/test/liquid.pl`) is a site reaction with `tally/2`:
liquid evaporates at a rate proportional to the share of its eight
neighbors that are not liquid, so a cell inside a drop never does and a
lone droplet does at the full rate; vapor condenses by its liquid
neighbors; both diffuse into free space, liquid seldom. Small drops
evaporate and large ones grow from the vapor: from a random mix the
liquid gathers into fewer, larger drops (`tests/test_liquid.mjs`, which also
checks lone droplets against e^-t and that liquid and vapor together are
conserved).

### Bonds and polymers

A *directed bond* joins two neighboring cells: an outgoing port of one
points at the other, and an incoming port of the other points back
(`spec/polymer-proposal.md`). A port is a field of a state holding a
direction or `null`, declared with `bond_dir(Pair, State, Dir, End)`, End
`in` or `out`; ports come in named pairs, one of each end. A reaction makes
or breaks a bond between its two cells by writing their port fields.
`carry(home:Pair, neighbor:Pair)` in a pair reaction moves the bonds at
a port pair of one cell of the pair to the other: the compiler works out
the bond's new direction (the output's port), a move that would leave a
partner out of reach cannot fire, and when the outcome fires the partner's
port is redirected to the bond's new cell. The tables stay pairwise; the
only work outside the pair is that one field rewrite in each partner
(`lib/rd_bond.pl`). Polymers are doubly linked lists of monomers
(`models/test/chain.pl`):

```prolog
cell(empty).
cell(m(I, O)) :- port(I), port(O).
port(null). port(D) :- direction(D).
bond_dir(b, m(I, _), I, in).
bond_dir(b, m(_, O), O, out).
m(_, _) + empty => empty + m(_, _) @ 1.0 :- carry(home:b, neighbor:b).
```

On the Moore world a chain of eight wanders and stays one list
(`tests/test_bonds.mjs` checks after every sweep that every pointer has its
partner and the list runs from head to tail); on the von Neumann world it
cannot move at all, since a single step changes a monomer's parity and
would leave a partner two cells away. A port may hold only some directions
(`cell/1` decides), and a bond is never carried to a direction its new port
cannot hold. With ports that hold only orthogonal directions on the Moore
world a closed ring is a flexible wall (`models/test/membrane.pl`): its
monomers step diagonally, jumping across corners, so it stays 4-connected
as it moves, and a particle inside that steps only orthogonally can never
pass it.

Port fields stay out of the tables. A field that a reaction only carries
(the body does not otherwise use it) is passed through as a *computed
copy*: its value goes through a small table for the reaction's direction,
16 entries packed in one 64-bit constant, and an entry that marks a
stretched bond makes the outcome impossible when it fires. The outputs'
legality under `cell/1` (rules on ports) and the partner fix-up's
directions are then settled at runtime, by a legality test built from the
structure of `cell/1` (see "How it compiles"). A fix-up lists the partner sites it writes, and the event-driven
kernels refresh them after the event as they do the pair, so bond models
switch kernels like any other. The direct kernel's pair totals count only
the outcomes whose computed copies are valid for the pair, so it never
draws a move that would stretch a bond; the checks that read the partner's
cell still reject at runtime (thinning, which is exact). On a chain of 8 on
a 24 by 24 board the four kernels agree on the event rate (9.65 to 9.70 per
unit time) and the event-driven ones simulate 30 to 50 times as much time
per second as uniformization, which spends its attempts on empty cells.

A port whose partner does not point back is no bond. When a carry finds
nothing pointing back, the cell that receives the port gets `null`
instead, so a chain broken from one side (a monomer erased, or a rule that
drops a bond without telling its partner) heals: each partner resets its
port the next time it moves. The stretch test reads only the pair, so until
then the partner moves as if still bonded. `tests/test_bonds.mjs` erases
the middle of a chain under three kernels and checks that both dangling
ports are reset within a few sweeps. Site reactions run beside bonds on the
same terms: one cannot reach a partner, so a monomer it removes, or a port
it drops, leaves the partner dangling until the partner's next move
(`models/test/decay_chain.pl`, where monomers decay at rate 0.02: 12 of
20 gone after 50 time units, and no port dangled for more than 5). A site
reaction's output must be legal under `cell/1`.

`bond_style(Pair, Options)` draws a port pair's bonds in the viewer's tile
drawing, under any icon: `color(C)`, `width(W)` (a fraction of a cell,
0.25 by default) and `radius(R)` (the rounding where a cell's two ports
of the pair turn, 0.25 by default). Each port draws half a bond, from its
cell's center to the edge it points through, so a bond whose two ports
agree is one line and a dangling port shows as a stub:

```prolog
bond_style(poly_b, [color('#e8eef7'), width(0.28), radius(0.3)]).
```

The tables are keyed by the fields the reactions actually read. What
tabulation no longer checks is settled at compile time another way: for
each clause with computed copies, every combination of the input fields its
outcomes copy (each over the values it takes in legal states) is built into
its two input states and, where both are legal, run through the outcomes,
whose outputs are tested with the same legality test. Nothing here lists
the legal states. A clause that can
never happen is rejected, with its line (`models/test/reject_bond_never.pl`:
on the von Neumann world every step stretches a bond), and the compiler
reports for each such clause how often it can happen ("the clause at line
46 can happen for 19.2% of the legal states it matches"), so a rule in
`cell/1` stricter than meant shows as a smaller share. A port is always a
field of its own, even where `cell/1` correlates it with others (the type
then holds some forbidden combinations, which are checked against `cell/1`:
table rows whose inputs cannot be legal are skipped, and outputs are
checked).
This is what makes nucleic acids affordable: `models/test/rna.pl` is RNA
folding as a two-tolerant walk (two bases share a cell only if they pair;
each pair designates a parallel and an antiparallel base; the rules on
single cells forbid pairing with the next-but-one base and parallel
stacking), with 39,691 states in 21 bits, and compiles in 7 seconds; with
its ports in the key its tables ran out of memory after 7 minutes.
`tests/test_rna.mjs` lets a 12-base strand that can fold into a hairpin
wander for 3,000 sweeps and checks after each that it is one backbone
spelling its sequence from its 5' end, that every cell obeys the rules and
every bond joins kinds that may meet; pairs form and break along the way
(stacking energies are out of scope). `models/test/replicate.pl` adds
template-directed replication in the manner of carnaval: free monomers
pair with a strand's bases, and two neighboring pairs whose template bases
are bonded join their other two bases with a bond antiparallel to the
template (all within the reaction's two cells). Among 128 free monomers an
8-base template yields faithful copies (up to 4 bases, several at once)
that come away as their bases unpair; since strands template one another
in turn, a copy can also extend the template past its end.

Four more systems use nothing but ports, writes within a reaction's two
cells and `carry/2` on one end (`tests/test_polymers.mjs` checks every
bond mutual after every sweep): free monomers that bond and unbond at low
rates and assemble into chains and rings (`models/test/assemble.pl`); a
chain that grows and shrinks at both ends (`ends.pl`); internal insertions
and deletions, U-W to U-V-W and back, a birth-death process close to
TKF91 with nothing inserted at the ends (`indel.pl`: an insertion carries
the out end of U's bond to the new V, so W's in port follows); and a
builder that parks a seed, walks north-west, north-east and south-east
laying monomers, and closes a diamond of four diagonal bonds around one
empty cell on its way back to the seed (`diamond.pl`). A growth spurt is
one rule (`spurt.pl`): the tip of a polymer runs a Markov chain over phases,
declared as `trans(I, J, Rate, Type)`; each transition extends the polymer
into an empty neighbor, leaving a monomer of Type, self-loops extend within
a phase, entries below the diagonal return to earlier phases, and a
transition to `done` ends it. Each transition needs the same empty
neighbor, so crowding slows the tip without changing the odds: over 60
spurts the runs in each phase have the geometric means the matrix gives.
Bonds also run
with declared clocks and in games (`models/games/pipeline.pl`'s snake),
and site reactions with `release/1` run on the clocked kernel too.

### Modules

A model may be split across files with `include('file.pl').` facts (paths
relative to the including file); the clauses are spliced in where the fact
appears, and cycles are rejected. `models/world/world.pl` is built this way.

### Worlds and directions

A model is compiled against a **world**: a small Prolog file in `worlds/`
that defines both the topology back end and the direction vocabulary the
model may use.

```prolog
neighbors([d(1,0), d(0,1), d(-1,0), d(0,-1)]).         % back end: offsets, in direction order (neighbours/1 also accepted)
boundary(periodic, periodic).                            % back end: x periodic; y periodic or periodic_sheared(N)
exports([is_up/1, is_down/1, is_level/1, is_mirror/2]).  % vocabulary visible to models
is_down(D) :- offset(D, d(0,1)).                         % rules over direction/1, num_dirs/1, offset/2
```

A direction is an index 0..k-1 into the world's neighbor list. World rules
may use `direction/1`, `num_dirs/1` and `offset/2`; each exported predicate is
evaluated at load time to ground facts and injected into the model. A model
sees `direction/1`, `num_dirs/1` and the exports, and nothing else, so the
world decides how much of its geometry a model can know (calling an
unexported predicate is a compile error). The model names its world with a
`world(Name).` fact or `--world=NAME|FILE` (default `vn`); a compiled module
is model x world.

| World | Neighbors | Vocabulary |
|---|---|---|
| `vn` | 4, clockwise from east | `is_next_dir/2`, `is_opposite/2` |
| `moore` | 8, clockwise from east | `is_next_dir/2`, `is_opposite/2` |
| `hex` | 6, axial coordinates, rotational order; `periodic_sheared(2)` | `is_next_dir/2`, `is_opposite/2` |
| `side` | von Neumann, with gravity | `is_up/1`, `is_down/1`, `is_level/1`, `is_mirror/2` (no rotation) |
| `compass` | Moore | `compass(D, Name)`, `is_next_dir/2`, `is_opposite/2` |

In the standard worlds `is_next_dir(L, R)` means R = L+1 mod k and
`is_opposite(O, D)` means O = D + k/2 mod k; opposition negates the offset,
while "next" is a cyclic order (a 45-degree turn is not a lattice symmetry).
Neighbor offsets are the same at every site. The lattice is
`Z^2 / <(W,0), (s,H)>`: `periodic` has s = 0, and `periodic_sheared(N)` has
s = -H/N and needs H divisible by N, so crossing the bottom edge shifts x by
H/N and crossing the top shifts it back. For axial hex coordinates N = 2 is
the shear that makes the torus a rectangle; the viewer draws sheared worlds
with each row offset accordingly, so a hex world wraps seamlessly in both
directions on screen. The kernels support offsets within distance 1 and up to
16 neighbors; `tests/test_geometry.mjs` checks every boundary crossing
against a reference torus. The same source can mean different state
spaces in different worlds: `cell(s(H)) :- direction(H)` has 4, 6 or 8
headings. `models/sand.pl` uses the side world.

`species(S, Color)` declares legal states and their display color together
(it stands for `cell(S)` and `color(S, Color)` with the same body).

A pair reaction with `dir(Dir)` in its body, `A + B => C + D @ Rate :-
dir(Dir), Body` (the clause `r(A, B, C, D, Rate, Dir)`), rewrites a cell
holding A and its neighbor in direction Dir, holding B, at `Rate` on that
bond. Dir may be a constant or bound by the body, and a reaction without
`dir/1` (an `r/5` clause) acts on every bond. Oriented pieces carry their heading in their state:

```prolog
cell(empty).
cell(s(H)) :- direction(H).
s(H) + empty => empty + s(H) @ R :-               % move: 30 times as fast along the heading
    dir(D), direction(D), num_dirs(K),
    ( D == H -> R is 30.0 * K / (29 + K) ; R is 1.0 * K / (29 + K) ).
s(H) + X => s(H2) + X @ 0.01 :-                    % turn left or right
    ( is_next_dir(H, H2) ; is_next_dir(H2, H) ).
```

This is `models/runtumble.pl`: with exclusion, persistent swimmers cluster
(the mean number of occupied neighbors of a swimmer rises from 1.17 under
random mixing to about 2.2 on the von Neumann lattice). `models/runtumble_mass.pl`
gives each swimmer a mass of 1, 2 or 3: a heavier swimmer also moves past a
lighter one, the two exchanging places (`s(M, H) + s(M2, H2) => s(M2, H2) +
s(M, H) @ R :- dir(D), M > M2, ...`) at the rates of a move into an empty cell, and
heavier swimmers are drawn brighter. On a board packed solid with light
swimmers, which then cannot move, a heavy swimmer still travels through
them (`tests/test_runtumble_mass.mjs`). `models/sand.pl`
falls at 3 a unit and slides at 0.5 (`is_down/1`, `is_level/1`), and never
rises.

For each direction d the compiler takes the model's `r/5` clauses and its
`r/6` clauses with Dir = d, and analyzes and tabulates them as usual. The
directions' cases are then merged into one set: a case that comes out the
same in every direction (every `r/5` case, and an `r/6` case that does not
depend on d) is kept once, and any other tests three direction bits placed
above the state bits of B (`b | d << 61`). A case that comes out the same in
a set of directions that some of those bits pick out is also kept once,
testing just those bits: on the Moore world a rule written `dir(D),
orth(D)` (D one of the four orthogonal directions, the even ones) is one
case that tests d's lowest bit, not four. Before a direction's clauses are
unfolded and analyzed, the clauses that cannot fire in it are left out: one
whose states, with the direction bound, match no legal state (a heading
field that only holds orthogonal directions, named by `dir/1`), or whose
body calls a helper that fails whatever the inputs (`orth(1)`). Each test is
a bounded search that keeps the clause when it runs out; the output is the
same, and Pipeline on the Moore world, whose rules all but the projectiles'
keep to the orthogonal directions, spends about 2 s on each diagonal
direction instead of 11. The uniformized and direct kernels draw the
bond's direction uniformly, as they do for isotropic models, the clocked
and sum kernels in proportion to the state's bound in each direction
(Kernels, below), and every kernel passes it in those bits, so the dispatch
and the bound M work unchanged; copies into outcomes have the state's width, so the
direction never reaches a written state. A model without `r/6` compiles to
the same bytes as before. (`dir/3` and `faces/2`, which weighted an
initiator's choice of direction, are gone; a model that still declares one is
rejected with a pointer to `r/6`.) All model predicates are tabled, and tabled
answers do not come back in clause order, so the compiler and the reference
evaluate `clock/2,3` and `color/2` clauses in order explicitly.

### Per-cell clocks

Without `clock/2,3` a model is a continuous-time Markov chain, simulated by
uniformization. A state with a clock declared holds a cell back after it
enters the state: entering it starts a delay of Gamma(Shape, Mean/Shape),
and when the delay is over the cell is armed and acts as the Markov chain
does, at its rates, until its state changes again. Only an actual change
starts a delay: a rule that leaves a cell's state as it was (the initiator
of `fire + rest => fire + fire`, or a neighbor copied through) leaves its
stage alone. A `swap` moves the clocks with the cells: the partner takes
its pending time and armed state to the initiator's old site (a fresh
delay instead if its state changed beyond the exchange), and the mover,
the cell that fired, starts a new delay at its new site, so a walker still
waits one delay per step (`models/test/swap_clock.pl`). A cell's time to its
next transition is the delay plus an exponential wait at its total rate R,
so for a cell to keep time with its clock, R should be large against
1/Mean. The first answer in clause order wins; a state with no clock
declared is always armed, the Markov chain itself.

* For an integer Shape k the delay is a chain of k hidden stages, each left
  at rate k/Mean, before the cell's transitions compete: a clocked model is
  exactly a Markov chain on states with a stage attached (a Coxian chain
  approximates other shapes), and deleting the clocks deletes the delays.
* Decay at rate R behind an exponential delay of rate Λ leaves a cell
  undecayed with probability (Λe^(−Rt) − Re^(−Λt)) / (Λ − R), and
  e^(−Rt)(1 + Rt) when Λ = R (`clock(X, 1)` with its default mean). A
  counter whose delays are Gamma(10, 0.025) and whose rate is 400 counts a
  renewal process with gaps of mean 0.2525 (`models/test/ticker.pl`);
  `tests/test_clock.mjs` checks both against these forms.
* Larger shapes make delays more regular (coefficient of variation
  1/sqrt(Shape)). Neighbors changed by the same reaction start their
  delays together, which gives local synchrony (`models/excitable.pl`).
* `clock(X, Shape)` takes Mean = `1/(deg * M_s)`, where M_s bounds the total
  hazard of the state X against any neighbor, computed per state (or per
  top-level alternative when enumerating its states would exceed the
  compile budget). Any positive Mean is allowed.
* An armed cell attempts at its bound with exponential gaps and fires with
  probability rate/bound (thinning), so a refused bond fix-up is a null
  event: bonds run with declared clocks (`models/test/chain_clocked.pl`).

The kernel for clocked models is event-driven. Next attempt times sit in a
fixed-size 4-ary tree of minima, stored as one implicit array: node 0 is the
root, the children of node n are 4n+1..4n+4, and the leaves are the cells'
times, padded with +inf to 4^k. Each internal node holds only the minimum
time below it. The array starts at 24 mod 32 bytes, so each group of four
children fills one aligned 32-byte block. To find the next cell, the kernel
walks down from the root, at each level to the first child whose time equals
its parent's. A rescheduled cell walks up its path, recomputing four-way
minima, and stops where a node is unchanged. Both walks take k =
ceil(log4 cells) levels, 8 at 256², against 16 for a binary heap. The shape
is fixed at `configure` (no pointers, swaps or position arrays). Event order
is exact: trajectories are identical to the binary heap's.

Times are nonnegative, so their bit patterns order as unsigned 64-bit
integers, and the tree compares them as integers. On x86-64, f64 minima and
comparisons compile to branches, which mispredict about half the time when
the minimum's position is random; integer selects compile to conditional
moves. The previous tree stored each node's minimum with the cell attaining
it and compared as f64: dropping the cell index cut the instructions per
event by a fifth, and the integer compares made events 1.5 times faster. A calendar queue
would be O(1) amortized but has an O(N) worst case, which the per-attempt
certificate cannot accommodate.

Gamma variates are `mean * g(q)` with q ~ Exp(1) (see below). g is tabulated at the points
q = 2^e (1 + j/128), e = -40..5 (5,889 entries, computed at compile time by
Newton's method on the regularized incomplete gamma function, to a relative
tolerance and with only IEEE arithmetic, so the table is the same on every platform), so a variate's
table position comes from q's exponent and top mantissa bits, with no second
logarithm. Exp(1) variates, used by the clocks and with exact epochs, come
from a 256-layer ziggurat (Marsaglia and Tsang 2000) tried once.
About 98% of draws take one random number (8 bits pick the layer, 53 give
the position), two table loads and a compare. Points in a layer's wedge get
the curve test, and the base layer's tail returns r − ln U. A point the
curve test rejects returns −ln U instead of a second try. Accepted points
are uniform under the curve, so the output is exactly Exp(1) (up to the
2^-53 grid of U), and a draw needs at most three random numbers, one `exp`
and one `ln`. The top layer's ceiling is set slightly above 1, so that its
area equals the others' exactly rather than to 6e-14. WebAssembly has no
`ln`; the kernel's is division-free (table of
1/c and ln c for the top 7 mantissa bits, then a degree-8 series), error
below 5e-16. Cell coordinates come from the index by multiplying by a
precomputed 1/W instead of dividing. Sampling and scheduling costs are fixed,
so the worst case stays certified.

Measured on the 256² excitable medium: 8.7 M events/s (from 3.4 M with the
first heap kernel and 5.7 M with the previous tree), about 1,020
instructions per event, worst observed 1,616 against a certificate of 2,155.
At 32² (everything in L1) an event takes 66 ns, and 114 ns at 256², so about
40% of the time at 256² is cache misses on randomly located cells.

A declared clock restarts only when its cell's state actually changes.
`reset_clock(home)` and `reset_clock(neighbor)` in a reaction's body
restart that cell's clock when the outcome fires, as if its state had
changed, though it may not have: the clock is part of the state, and the
effect lets a rule touch it without changing anything else. A cell that
waits for a quiet spell needs it: in `models/test/reset_clock.pl` a cell
waits one second before it finishes, and a neighbor that pokes it ten
times a second with `reset_clock(neighbor)` keeps it waiting, while one
that pokes it without the effect changes nothing (`tests/test_clock.mjs`).
Kernels without clocks ignore it.

### Kernels

Four kernels simulate the Markov model exactly. They differ in how they
choose what happens next, and so in what they waste:

* **Uniformized.** Every oriented bond is offered attempts at the global
  bound M, and an outcome of rate r fires with probability r/M. An attempt
  is one table lookup with no data structure, and the worst case per attempt
  is the smallest (342 instructions for `rps.pl`). It wastes attempts
  wherever a pair's total rate is below M.
* **Clocked (shape 1).** Each cell in state s has an exponential clock at
  `deg * M_s`, its own state's bound, in the 4-ary tree of next times; the
  earliest fires and thins within the cell. With `r/6` the clock runs at
  the sum of the state's direction bounds B_s(d), each at most M_s: the
  cell takes bond d with probability B_s(d) over their sum and fires an
  outcome of rate r with probability r / B_s(d), so the outcome fires at
  rate (sum B) (B_s(d) / sum B) (r / B_s(d)) = r, as it does at
  `deg * M_s`. M_s adds up the clauses of every direction, and a state
  whose rules act in one or a few directions has most of its B_s(d) far
  below it: a runner in Pipeline attempts at 72,000 a second instead of
  566,000, a walker in `models/test/heading.pl` at 2 instead of 8
  (`Simulation.TIGHT_DIRECTIONS = false` restores `deg * M_s` for
  comparison). It wastes attempts only where a cell's rate depends on its
  neighbors. A tree update stops at the first unchanged minimum, usually
  after a level or two.
* **Sum tree.** The same per-cell rates (with `r/6` the same direction
  bounds, from the same table), sampled the other way: one
  exponential wait from the total, then a uniform walk down a tree of sums
  to the cell (the minimum of exponential clocks has the law of the total,
  and the cell that attains it is chosen in proportion to its rate). It
  makes the same attempts as the clocked kernel. An update rewrites the
  whole path, since every ancestor's sum changes; a cell whose new state has
  the same bound is not updated.
* **Direct.** A sum tree of each cell's exact rate, the sum of its bonds'
  pair totals, which are stored (8 bytes per bond). Every draw fires. An
  event recomputes the totals of the bonds of each changed cell, in both
  directions (2k pair totals), and the leaves of those cells and their
  neighbors.

`--kernel=auto|uniformized|clocked` chooses at compile time (`--clocked` is
`--kernel=clocked`). `auto`, the default for constant-rate models without
`clock/2,3`, compiles all four into one module, sharing the attempt
function, and the runtime chooses among them. The best kernel depends on the
configuration, and the configuration changes during a run: in
`models/cavern_tiny.pl` the ratio of uniformized to clocked attempts is 40
at `init/2` and about 1.8 a few time units later. Before each slice of
attempts (16 per cell under the uniformized kernel, 2 per cell under the
others), the runtime estimates each kernel's cost per unit of simulated
time: its attempt rate (cells deg M; the sum over the cells of their
states' attempt rates, `deg * M_s` or the sum of the direction bounds, from
`class_load`; the event rate over the last slice for the direct
kernel) times its cost per attempt relative to a uniformized attempt, the
ratio of the module's certificates. It moves to a kernel 1.5 times cheaper
than the current one. The estimates use no wall-clock timing, so a seed
gives one trajectory. The sum tree costs 1.4 to 1.6 times as much as the
clocked kernel for the same attempts on every model below, so `auto` never
takes it; `sim.setKernel('sum')` does.

A switch is exact. Entering an event-driven kernel builds its tree from the
grid at the current time, which is the law of exponential clocks, and time
carries over. `sim.runUntil(T)` stops the event-driven kernels exactly at T,
in switching modules and in models with `clock/2,3` (the first event past T
stays pending), so the grid is then the state at T under every kernel, and
the trajectory does not depend on how the run is sliced (`tests/test_stop.mjs`). A board on which nothing can happen has time +inf.
Modules on grids larger than 2^20 cells stay uniformized. Time-dependent
rates, the epoch options (`--exact-epochs`, `--epoch-batch`) and `--profile`
keep `auto` on the uniformized kernel, and `clock/2,3` always use the
clocked one. `rdc.pl` prints the four worst cases; the main certificate of
a switching module is the uniformized one.

Simulated time per wall-clock second at 256² (`make kernel-bench`, writing
`bench/kernels.json`; from `init/2` or uniform states, 3 s per kernel after
a warm-up):

| Model | uniformized | clocked | sum tree | direct | auto |
|---|---|---|---|---|---|
| `bench/fire` (rates 10^-4 to 9·10^6) | 3.4·10^-5 | 2.14 | 1.37 | 5.53 | 5.28 (91 switches) |
| `cavern_tiny` | 120 | 44 | 31 | 69 | 118 |
| `cavern_large` | 60 | 24 | 17 | 8.2 | 59 |
| `rps` | 112 | 26 | 18 | 12 | 113 |
| `foodweb/web` | 110 | 50 | 33 | 15 | 110 |
| `settle/settle` | 55 | 53 | 35 | 47 | 52 (clocked) |
| `runtumble` (`dir/3`, before `r/6`) | 142 | 116 | 81 | - | 141 |
| `world/geology_alone` | 48,500 | 9,270 | 5,990 | 6,520 | 47,600 |

On the fire model the clocked kernel is cheaper between fires and the direct
kernel during them (burning cells have bound 9·10^6, and their actual rate
is much lower once their neighbors have burnt), and `auto` follows. Costs
per attempt relative to a uniformized attempt, measured: clocked 4.3 to 7.2,
sum tree 6.3 to 10.8, direct 13 to 40 (pair totals cost more in models with
more rule units).

`tests/test_kernels.mjs` checks the law. Under each kernel, and with the
kernel cycling through all four every 0.25 time units, decay matches
exp(-0.3 k t). `models/test/two_speed.pl` (slow x to y, fast y to z)
matches its closed forms under each kernel and under `auto`, which starts
uniformized and leaves it once y has gone. In `rps.pl` (interacting cells)
the mean densities over 60 replicates at t = 2 agree between every kernel
and the uniformized one.

### Time-dependent rates

`time(T)` at the top level of a reaction body binds T to the current global
time, and T may then appear in the rate, and only there:

```prolog
a + X => b + X @ 0.3 * (1 + sin(T)) :- time(T).
```

Rates are arithmetic terms over T built from numbers, `pi`, `+ - * /`,
integer powers, `min`, `max`, `abs`, `sqrt`, `sin`, `cos`, `exp`, and
`acos(cos(X))`, which is X folded into [0, pi] (a triangle wave in X), and
`periodic(T, P, [X0-V0, X1-V1, ...])`, the values Vi at knots placed at
fractions of the period, 0 =< X0 < X1 < ... < 1, linear between them and
repeating with period P. `sinusoidal(T, P, Phase)` is its smooth counterpart,
(1 + cos(2π(T/P - Phase))) / 2: in [0, 1], period P, peaking at the
fraction Phase of the period; the compiler expands it to a cosine, so
harmonic mode applies.

**Declared basis functions.** A model can name its time functions and keep
time out of the rules altogether:

```prolog
time_basis(night, T, periodic(T, 4, [0-1, 0.25-0, 0.75-0])).  % a model predicate: the body may compute E
time_basis(season, T, sinusoidal(T, 365, 0.5)).               % peaks at midsummer, day 182.5
a + X => b + X @ R :- basis(night, N), basis(season, S), R = 0.05 + 0.4 * N + 0.1 * S.
```

`basis(Name, Y)` (generated from the declarations; a model may not define
it) binds Y to an opaque symbol for the function's value at the reaction's
time. A rate may use these symbols only linearly: in sums, differences and
negation, multiplied or divided by factors free of basis symbols and of
time. Anything else (`N * N`, `max(0, N - 1)`, `N * T`) is rejected
(`basis_not_linear`). The compiler then substitutes the definitions, so each
rate is a constant plus time-free multiples of declared functions, and its
time dependence is known exactly instead of inferred. Such models stay on
the uniformization kernel, in one of these modes.

* **Piecewise linear** (exact). If every time-dependent rate is periodic
  with one period and linear between knots (built from `acos(cos(W t + c))`,
  constants, sums, constant factors, `min`, `max` and `abs`;
  `rd_texpr:texpr_pl/3` tracks the knots symbolically), the knots of all
  rates cut the period into segments. Each outcome stores its value and
  slope per segment, the kernel keeps the segment and the time τ since its
  start, and a rule's rate is v + sτ. The attempt rate m(t) joins the
  largest possible total at each knot by straight lines; every total is
  linear between the same knots, so m covers them all. Within a segment
  m = α + βτ, its integral is quadratic, and each attempt time is
  τ = 2Λ / (α + sqrt(α² + 2βΛ)) for the integrated rate Λ reached by the
  gaps (see "Attempt epochs" below). Attempt times do not depend on the lattice, so the clock
  runs one attempt ahead and the processor overlaps the next draw with the
  current selection.

* **Harmonic** (exact). If every time-dependent rate is
  A + sum over m of (B_m sin(mωt) + C_m cos(mωt)), harmonics m = 1..K of one
  ω with K =< 8 (recognized through sums, constant factors and phases;
  `rd_texpr:texpr_trig/4`; the base is the largest ω_min/j, j =< 8, of which
  every frequency is a multiple), each rate is stored as the vector
  (A, B_1, C_1, ..., B_K, C_K) and each row total as the vector sum. The
  kernel computes sin(mωt), cos(mωt) for m >= 2 from sin(ωt), cos(ωt) by
  angle addition (four multiplications per harmonic per step). The envelope
  stays at one frequency: a total's harmonics above the first are bounded by
  their amplitudes |(B_m, C_m)| and added to its constant.
  `models/test/harmonics.pl` (m = 1, 2, 3, declared with `time_basis/3`)
  matches its closed-form decay and the reference rates. For K = 1 the
  kernel keeps
  s = sin(ωt), c = cos(ωt) in two globals. A rule's rate is A + Bs + Cc, so
  the row skip and the outcome scan work as for constant rates, with no
  rejection step. Nonnegativity is checked exactly (A ≥ sqrt(B² + C²)).
  Attempts arrive at rate cells · deg · m(t), where
  m(t) = a + b sin(ωt) + c cos(ωt) dominates the total hazard of every
  possible proposal at every time; it is fitted at compile time to the
  smallest daily mean (a weighted one-center problem; `envelope/3` in
  `lib/rd_codegen.pl`), so few attempts are wasted at the quiet time of day.
  Each attempt time inverts the integrated rate against the gap, as
  Chen and Schmeiser (1992) do for trigonometric rates: series reversion of
  the closed-form integral, in substeps when a step is long, with a Newton
  step that brings the error to rounding. A constant m needs no inversion.
* **Thinning**, for anything else (or with `--no-harmonic`, which turns off
  both exact modes). The stored rate
  is the outcome's bound U, an attempt that selects the outcome fires it with
  probability r(t)/U, and attempts arrive at the constant rate
  cells · deg · M.

**Attempt epochs.** In every mode the board's attempts form a point process
of rate G·m(t), G = cells · deg (m = M for constant rates and thinning). The
gaps between attempts are measured in integrated rate G∫m and converted to
time by the mode's inversion, so what follows holds for constant rates,
thinning, and the harmonic and piecewise-linear daily rates alike.
`--epoch-batch=B` sets the gaps:

* **B = 1** (`--exact-epochs`): each gap is Exp(1) from the ziggurat, and the
  attempts are a Poisson process, exactly.
* **B = 0**, mean steps (the default for constant-rate models): each gap
  is 1. With constant rates the state is the same function of the attempt
  sequence either way, so this is the exact process conditioned on the number of attempts made by each time. Averages
  of board-wide quantities change by about ½ h''(t) t / (G M) (h the exact
  average), of order 1/cells, and the law of anything that depends on m
  cells (counting every cell whose attempts can affect it by time t) by at
  most about m / cells in total variation, the distance between a binomial
  and a Poisson count. Board-wide totals lose the variance the Poisson
  attempt count adds, h'(t)² t / (G M), which is of the order of their own:
  for pure decay to surviving fraction ρ it is the share ρ ln(1/ρ) / (1 − ρ)
  of the exact variance, nearly all of it at the start and half at ρ = 0.3.
* **B ≥ 2**, batches (the default for time-dependent rates, B = 64): every B attempts the kernel draws
  the batch's length L ~ Gamma(B, 1) and spaces its attempts L/B apart. The
  B-th, 2B-th, ... attempts then fall exactly at Poisson epochs, so board
  totals keep the attempt count's variance on every scale above a batch;
  inside a batch the count is conditioned as with mean steps, and the
  variance lost shrinks by the factor B / (4 G M t) or so. Gamma(B, 1) comes
  from a cubed normal (Box–Muller) with an acceptance test (Marsaglia and
  Tsang 2000), tried twice: at B = 64 a try is rejected with probability
  4.3e-4, and after two rejections (2e-7) the proposal is used. A refill
  costs about 300 instructions, five per attempt at B = 64, and the
  certificate charges one refill of two tries to every attempt.

The variance of the surviving count in pure decay on a 32² board (1,500
seeds; independent cells give 57, 216 and 215):

| t | mean steps | batches of 64 | batches of 1024 | exact |
|---:|---:|---:|---:|---:|
| 0.05 | 1.6 | 48 | 5.1 | 57 |
| 0.3 | 35 | 207 | 97 | 212 |
| 1 | 93 | 215 | 195 | 213 |

A batch of 1024 is a whole sweep of this board (0.8 time units), which is
why it loses variance early. With time-dependent rates, batches and mean
steps place epochs at deterministic quantiles of the attempt-rate integral
within a batch. Harmonic mode recomputes sin and cos from the time every
4096 attempts, since equal steps would round the rotation the same way each
time. The kernel keeps the time except with constant rates and mean steps,
where time is attempts / (G M).

`--clocked` puts a model on per-cell clocks instead (default `clock(_, 1)`),
with thinning at each attempt epoch; a cell's next attempt date is drawn when
the cell is written (or after its own attempt) and is never revised. It is
exact, and it is the fallback for time dependence outside the harmonic and
piecewise-linear forms when exact epochs matter. It can also win when most cells are idle, since a
state with no outgoing hazard is never scheduled.

`tests/test_time.mjs` replays the kernel's random numbers to check that the
integrated attempt rate over a step equals the drawn Exp(1) in
`--exact-epochs` builds (replaying the ziggurat's fast path, wedge test,
tail and fallback; to 4e-13 in harmonic mode and 3e-14 in piecewise-linear
mode, on 3×3 and 8×8 grids where steps are long) and equals 1 with mean
steps, that attempt counts are Poisson with exact epochs in all four modes
(and over whole batches by default), that batches keep the board-wide
variance of decay and mean steps do not, that m(t) covers
every pair's total rate, that the clock state survives 10⁴ periods, and that
decay and a two-state daily cycle (`models/test/daily_alt.pl`) follow their
closed form and ODE.

On `models/test/daily_rps.pl` at 256² (every cell active), and on the same
model with each rate replaced by its daily mean:

Attempts/s with each choice of epochs (the machine's speed varied by about
10% between runs; each column was measured interleaved with the others):

| Kernel | Mean attempt rate per bond | Mean steps | Batches of 64 | Exact epochs |
|---|---:|---:|---:|---:|
| constant rates (daily means) | 0.5 | 55 M | 48 M | 45 M |
| piecewise linear | 0.5 (0.1 to 1.1 over the day) | 39 M | 37 M | 31 M |
| thinning (`--no-harmonic`) | 1.7 | 47 M | 41 M | 39 M |
| per-cell clocks (`--clocked`) | 1.7 | 8.7 M events/s | | |

Time units/s are attempts/s divided by cells · deg · (mean attempt rate):
about 420, 370 and 340 for the constant column, 300, 280 and 240 for
piecewise linear, 106, 92 and 88 for thinning, and 20 for the clocks. The
harmonic kernel runs a version of the model written with sine and cosine
(`0.6 − 0.5 cos ωt`, `0.3 + 0.3 cos ωt`) at 23 to 26 M attempts/s with any
epochs; its inversion, not the draw, dominates. Drawing Exp(1) as −ln U cost about 14 ns per attempt; the
ziggurat raised the exact piecewise-linear kernel from 22.5 M to 33 M
attempts/s, the exact harmonic kernel from 19 M to 25 M and the clocks from
5.3 M to 5.7 M events/s (before the tree change above).

The compiler bounds each time-dependent rate over t in [0, inf) by interval
arithmetic and rejects rates that are unbounded (`exp(T)`) or may be negative
(`sin(T)`), as well as T in a guard, in an output, or outside reaction
bodies (`clock/2,3`, helpers). The bound U is the outcome's static
rate, so tables, row skips and M are unchanged. After an outcome is selected
by U, it fires with probability r(t)/U (thinning, one extra uniform draw),
which makes its probability exactly r(t)/lambda. The kernel evaluates the
expressions with its own `exp`, `sin` and `cos` (range reduction and
polynomials; relative error about 2e-16 for moderate arguments).
`tests/test_time.mjs` checks those functions, the module's per-pair rates at
four times against the reference, and a seasonal decay against its closed
form `exp(-0.3 k (t + 1 - cos t))`.

#### Daily rates: `models/lib/daily.pl`

World models reach time through a header. A model includes
`models/lib/daily.pl`, defines `day_length/1`, and gives each time-dependent
rate nonnegative weights on a constant and four triangular pulses, which
peak at midnight, 6:00, noon and 18:00 and fall to zero at the neighboring
peaks:

```prolog
include('../lib/daily.pl').
day_length(20).
daily(wolf_move, [always-0.05, night-0.4]).    % 0.45 at midnight, 0.05 from 6:00 to 18:00
c(G, wolf) + c(H, none) => c(G, none) + c(H, wolf) @ R :- daily_rate(wolf_move, R).
```

The header declares the pulses with `time_basis/3` as `periodic` knots, for
example `time_basis(night, T, periodic(T, D, [0-1, 0.25-0, 0.75-0]))` on a
day of length D: 1 at midnight, falling to 0 by 6:00 (a quarter of the
day), 0 until 18:00, rising back to 1, and `daily_rate/2` reaches them through
`basis/2`. Each pulse lies in [0, 1], so each weighted term is itself a
rate, and a rule is a superposition of Poisson channels sharing one
separable time dependence. The four pulses add up to 1, so the weights reach
exactly the nonnegative rates that are straight lines between those four
hours, and every such rate is in the piecewise-linear form above. Smooth
daily rates (`sin`, `cos` at multiples of one frequency) compile in harmonic
mode; other shapes fall back to basis mode, thinning or `--clocked`.

`lib/rd_ref.pl` implements this semantics directly by grounding. It is the
oracle every other layer is tested against, and is never used by the compiler.

#### Basis mode: rates that mix time profiles

When neither the harmonic nor the piecewise-linear mode applies, the
compiler tries to write every time-dependent rate as c0 + sum c_k phi_k(t),
with time-free coefficients c_k > 0 and at most 8 bounded functions
phi_k >= 0 (`texpr_basis/2`: the phi_k are the maximal subterms containing
the time that are not sums, differences, or products and quotients with
time-free factors; constants are folded and the identity is checked
numerically). The generator is then L_0 + sum phi_k(t) L_k, so the process
is a superposition of independent channels. Each L_k is compiled as a
constant-rate model with its own tables and bound M_k; the kernel keeps each
channel's next proposal time, runs the earliest, and draws that channel's
next time:

* periodic piecewise-linear phi_k: exact inversion, a quadratic per segment;
* exp(a t + b) with a < 0: exact inversion with one logarithm, and the
  channel stops once its integral is used up;
* anything else: thinned against its maximum, evaluated only when one of
  its outcomes is selected.

It is chosen automatically when its mean proposal rate is at most half the
thinning bound (a basis proposal costs about twice a thinned one); `--basis`
forces it and `--no-basis` turns it off. With `time_basis/3` declarations
the decomposition is exact by construction. Without them, detection is
syntactic: equal functions written differently become separate channels;
products of time functions and negative coefficients are not decomposed,
and such models fall back to thinning against a constant bound.

| model (256², mean of 5 runs) | mode | attempts/s | time units/s |
|---|---|---:|---:|
| `daily_rps` | piecewise linear | 37.8 M | 288 |
| `daily_rps --basis` | basis (3 channels) | 29.7 M | 226 |
| `basis_pulses` (narrow pulses of periods 4 and 30, decaying transient) | basis (4 channels) | 33.2 M | 525 |
| `basis_pulses --no-basis` | thinning | 44.9 M | 26 |

`tests/test_time.mjs` checks the mixed decay model `models/test/basis_decay.pl`
(a constant, an exponential, triangular pulses of periods 4 and 30, |sin t|:
five channels) against exp(-k int r) with every kind of epochs, and runs the
daily models' rate, long-run and ODE tests on forced basis builds.

## How it compiles

```
model.pl --rd_load--> sandboxed tabled module + clause data
         --rd_type--> factored cell type with a bit layout
         --rd_unfold--> reaction clauses with helpers unfolded where it pays
         --rd_analyze--> residual cases: tests, key fields, copies, tables, bound M
                         (--rd_lower--> or a clause body as code: paths, leaf tables)
         --rd_units--> dispatch groups of merged, compressed units
         --rd_ir--> the pair program (a register-machine IR), its bounds and certificate
         --rd_codegen + rd_wasm--> model.wasm + model.json (metadata, certificate)
```

**Cell type inference** (`lib/rd_type.pl`). Goals in a `cell/1` clause body
that share no variables are independent, so the clause denotes a product and is
never enumerated. Each component is enumerated on its own, grouped by principal
functor, and split into the finest product partition of argument positions.
Constant fields fold into the skeleton and single-alternative sub-types are
inlined. The result is a tagged union of products with a bit layout.
Alternatives from different `cell/1` clauses must be disjoint (checked) so the
encoding is injective. States are limited to 64 bits by default. With
`--wide` a state may take any number of bits: one wider than 64 takes
several words (see "Wide cells and the cell layout" below).

**Specialization on A and B** (`lib/rd_analyze.pl`). Each reaction clause is
matched, by Prolog unification, against every alternative its input patterns
can select. Each match is a *case* with mask tests on the A and B codes. Every
input field the match reaches is classified:

* *key*: read by the body or rate, repeated, or not copyable. Its code is
  part of the table index.
* *copy*: appears once in the input, not in the body, and lands in C or D on a
  field of identical type. It costs a shift, a mask and an or, however large its domain.
* *drop*: never used again.

A joint field (correlated holes that `cell/1` admits only in some
combinations, coded as an index into its list of tuples) is copied the
same way when its holes appear only in the outputs, all together as the
same list on a field of the same tuples; any other use makes it a key
(an output that splits its holes demotes it, and the case is
re-tabulated). A key on a joint field that a rule reads only in part (a
pick-axe in the dominant hand of a (buff, dominant, off-hand) triple) is
compressed by the classes below, the outcome stored relative to the
input's code where the output keeps the triple, so the rule's table has a
row per class rather than per tuple (`models/test/hands.pl`: 2,556 tuples,
2 classes for digging). Two bundled models copy joint fields this way
where they had keyed on them: Pipeline's snake segments (an in-port and an
out-port that differ) and `models/test/replicate.pl`. Their tables shrink
(2,058,736 to 1,952,416 bytes, 107,964 to 87,740) and their outcomes are
the same (`tests/test_derived.mjs` against the previous build: 3,125,000
and 4,205,000 sampled pairs and directions).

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
branches can produce the same answer for the same `(A,B)` (set semantics
within a clause: a distinct answer `(C, D, Rate, gains)` counts once, and
distinct answers add). The unfolder proves this for every pair of branches by
compiling their conjunction as a clause and requiring it to have no outcomes,
and refuses the unfolding otherwise (`models/test/overlapping_helper.pl` is a
case it must refuse). The choice is cost-driven: estimated table entries plus a
fixed overhead per case. A negated helper given by facts, `\+ blocked(Y)` with Y a whole
state of the clause's head, is unfolded over the cell type: one branch per
top-level alternative that some state matching no fact can take, the test
dropped where no fact matches the alternative and kept where a fact covers
it in part. The neighbor is then keyed on the alternatives the test
separates rather than on every state (`models/test/negation_unfold.pl`:
8,424 table bytes instead of 19,664). Listing the allowed kinds in a
positive helper does the same.

**Legality without enumeration** (`lib/rd_type.pl`, `lib/rd_bond.pl`).
A partner fix-up, a release and a computed copy can write a port value
that `cell/1` forbids in combination with the rest of the state, so the
kernels test the new state when the outcome fires. The test is exact and
reads the type rather than the states. An alternative's states are the
product of its clause's components, each enumerated exactly, so a code is
legal if and only if its tag names an alternative, the bits above that
alternative's payload are 0, and each field holds one of its type's codes;
except where a port is a field of its own although `cell/1` correlates it
with other fields, and there the component's fields together must hold
one of its tuples. Each such field or component is a *piece*: a bit range
with the set of codes it may hold. Pieces that allow every code are left
out, and adjacent pieces are joined while the range has at most 12 bits
(their sets multiply). The kernel keeps a record per tag value (the mask
of bits that must be 0, then a shift, a mask and a byte-map base per
piece) and the pieces' byte maps, so a test is a few loads: Pipeline's
alternatives have at most two pieces, the widest 11 bits. The bitmap of
every legal code that this replaced listed every state, and grows with the
state count (adding 7 bits of hit points, class and level to Pipeline's
runners would have made it over a million states); the records grow with
the number of alternatives and the pieces with the widest field. A field
or correlated component wider than 16 bits is rejected. The compile-time
report of which clauses can happen uses the same test.

**Uniformization bound.** M must bound the total outgoing hazard of every
`(A,B)`. Cases whose tests pass together are pairwise compatible, so
`max over cases c, over top-level alternative pairs, of the sum of row maxima of cases compatible with c`
is a valid bound. It is exact for `rps`; for `cavern_tiny` it is 1.55 against
an exact 1.45 (it counts identity outcomes).

**Dispatch and merging** (`lib/rd_units.pl`). `attempt(a, b, u)` starts with
one `br_table` on the top-level tags of A and B, selecting the group of cases
compatible with that pair; tag tests the dispatch has established are dropped
from the cases. Dispatch is on both tags while the table of labels has at
most 4,096 entries (tags of up to 6 bits, 64 top-level alternatives), then on
A's tag alone up to 1,024 alternatives (`--dispatch=a` forces A's tag alone,
for tests). On A's tag alone a group holds every unit whose A matches, for
every B, and merging and laying out such groups grows faster than their
units: with the limit at 256 labels (4-bit tags), a 17th top-level
alternative in Pipeline took the compile from 171 s and 964 MB to 317 s and
1.43 GB and the worst case from 21,371 to 44,282 instructions an attempt,
and a three-slot bag as the 17th ran the native compiler out of its 1 GB
stack; with dispatch on both tags the bag compiles in 195 s and 966 MB. Within a group, cases are then merged greedily into *units*,
the inverse of unfolding: a merged unit's key is the union of the bit ranges
both cases read (their keys and remaining mask tests), so one lookup replaces
two sets of tests, keys and row skips. Each stored outcome carries the index
of its copy program, so cases that copy different fields can share a table.
Merging stops at 256 entries per unit after class compression
(`--max-merge=N`, `--no-merge`; `--no-classes` disables compression;
`--no-derived` turns off derived keys, below).
Merged rows are computed from the units' own tables, so merging is exact by
construction (and checked by the differential tests). Because each unit row
is now one (A,B) class, `M_group = sum of unit row maxima` is a second valid
bound; the smaller of the two is used. It is exact for `rps` and `cavern_tiny`.

**Equivalence classes and relative outcomes** (`lib/rd_units.pl`). A unit's
table is indexed by its key fields, but many field values behave identically.
For each key field, values v and v' are equivalent if the rows agree for every
assignment of the other fields; the table is then indexed by class tuples,
and a byte map from raw value to class sits in front of it (one load per
field). Classes alone do little when an outcome writes a value computed from
the field (D's energy := A's energy - 1 makes every energy distinct), so
outcomes are first stored relative to the input where that helps: the output
field becomes a copy of the input field plus a stored offset, and copies are
combined by integer addition so the offset and the copied value recombine
exactly. A link is kept when it reduces the number of distinct stored values
at that output position. In `cavern_large`, energy collapses from 32 values to
3 or 4 classes and tribe from 8 to 3 (the marking rule sees tribe mod 3).
Signal channels stay at 8: diffusion's guard `S1 > S2` compares two fields,
which per-field classes cannot factor.

**Derived keys** (`lib/rd_derived.pl`). A rule that adds up bonuses read
from many fields of both cells (an attacker's class, level, weapon and
buff against a defender's class, level, shield and buff) has a table that
is the product of all their ranges, although its outcome depends on the
fields only through the sum. A derived key is one key component

    K = c + T_1[f_1] + ... + T_n[f_n]

with T_i a small integer table per field, so all the states with the same
sum share a row; the mixed-radix key is the special case T_i[v] = stride_i * v.
The compiler finds K in the rule as it is written, with no declaration:

* The body is read as a conjunction, the model's single-clause helpers
  inlined (tabled, non-recursive, six levels deep at most; a helper whose
  head would bind a field stays a call).
* A *linear definition* is a goal `X is E`, `E` built from variables and
  integer literals with `+`, `-` and unary minus, `X` defined once. Its
  *leaves* are the variables `E` reaches through other linear definitions.
* A leaf is a whole field of an input state holding integers, or a
  variable bound by a *group*: goals connected through variables other
  than fields and defined variables, which read at most one field, use
  only pure goals (arithmetic, comparisons, `=`, `==`, `member/2` and the
  like, the model's tabled predicates, and control constructs of these)
  and share nothing with the outputs, the rate or the other goals.
* A defined variable may be used elsewhere only inside arithmetic (the
  right side of `is/2`, a side of a comparison, the rate), after its
  definition. A definition that breaks this (a sum that is also an
  output, say) is dropped and stays in the body, and the analysis is
  repeated.
* Every maximal subterm of an arithmetic expression built from defined
  variables, integer fields and integers with `+`, `-` and unary minus is
  replaced by `c + K` or `c - K`; a comparison `L op R` whose two sides are
  such terms is read as `L - R op 0`. Subterms whose leaf coefficients
  agree up to sign share one K, so the attacker's sum and the defender's
  become one key in `exp(-(A - D))` or in `A > D`.
* A group that reads one field and binds no leaf (`slot(Sh)`, a type test)
  is dropped if it succeeds for every value of the field, and otherwise
  stays in the body (the field is then a key as before).
* A joint field counts as one field: a group may read any of its holes,
  and is evaluated for each of its tuples (a lookup on the triple
  `hand_attack(Buff, Dominant, Off, X)` is one term of the sum).

*Why this is exact.* Each group is run at compile time for every value of
its field and must give exactly one distinct tuple of integer values (a
group that fails or gives two for some value leaves the clause on raw
keys). Fields are bound before the body runs, and a group shares nothing
else with the rest of the body, so it sees the same bindings in the
compile-time run as in the original body. The body's answers (a set, per
clause) are therefore those of the residual body with each defined
variable replaced by its value, an integer function of the fields; a
replaced subterm and `c + K` evaluate to the same integer, since integer
arithmetic is exact. The residual body reads the fields that only groups
read through K alone, so every outcome and rate is a function of K and the
remaining keys, and tabulating over the values K can take is the same
table, keyed differently.

A field that is still a raw key of the case (the victim's buff, which
the follow-up "an unbuffed victim goes berserk" reads) contributes to K
from its raw value while the table is filled; the kernel adds up the
others. Each such field has an `i32` table of 2^w entries; an illegal code
reads the field's smallest value and the first table is offset by the
smallest sum, so the sum lies in 0 .. B-1 for every code, B the width of
the interval of sums: the clamp to [Lo, Hi] holds by construction and
costs no comparison. A byte map then takes the sum to its class
(equivalence classes, above), which merges saturated sums when the model
clamps (`max(-3, min(3, A - D))`), and the class enters the key at its
stride. The rows are filled only for reachable sums. The bounds need
nothing new: M, the per-state clock bounds and the direction bounds
maximize over a unit's rows, and the clock and direction bounds, which
look up only the A side's raw fields, maximize over a derived component as
over any B-side one. A unit with a derived key is not merged with others
(merging reads bit ranges). The cache keys hold the option, and the raw
memo is keyed by the rewritten body, whose tuples hold K's value.

A derived key is used only where it makes the case's table smaller; any
other clause compiles exactly as before, and every bundled model is
byte-identical to its build without derived keys. `--no-derived` turns the
recognition off. A clause that carries or releases bonds keeps raw keys.
In a model with bonds a row is filled for every reachable sum whatever the
raw keys, and `cell/1` may make a sum unreachable with some raw values; if
such a row gives an output `cell/1` forbids, the clause falls back to raw
keys (which reports the error only if a legal input gives that output).

*Writing a rule so that its key is recognized.* Compute each side's bonus
as a sum of lookups that each read one field, and use the sums only in
arithmetic:

```prolog
attack(C, L, G, B, A) :- class_bonus(C, CA, _), level_bonus(L, LA), gear_attack(G, GA),
    buff_bonus(B, BA, _), A is CA + LA + GA + BA.
defense(C, L, G, B, D) :- class_bonus(C, _, CD), level_bonus(L, LD), gear_defense(G, GD),
    buff_bonus(B, _, BD), D is CD + LD + GD + BD.
hit_chance(A, D, P) :- X is max(-3, min(3, A - D)), P is 1 / (1 + exp(-X)).
f(C, L, G, B, H, Dir) + f(C2, L2, G2, B2, H2, F2) => ... @ R :-
    dir(Dir), attack(C, L, G, B, A), defense(C2, L2, G2, B2, D0),
    facing_penalty(Dir, F2, Pen), D is D0 - Pen, hit_chance(A, D, P), ...
```

Each lookup must give one integer for every value of its field (write a
default clause rather than let it fail); a lookup that reads two fields
(`shield_count(Slot1, Slot2, N)`) is not a group, so write one lookup per
field and add them. Put the combination in one place, `A - D` or `A > D`:
in `0.5 + A - D` the float splits it, and `A` and `D` become two keys.
`(Sh == shield -> S = 1 ; S = 0)` is a lookup on `Sh`; a relation between a
field and the direction, such as `facing_penalty(Dir, F, P)` in a rule with
`dir(Dir)`, is a lookup on `F` (the direction is a constant in each
direction's clause). A sum that is also written to a state (`H2 is H - N`
in an output) keeps its fields as keys; that is the right place for the
quantities a rule stores, and derived keys for the ones it only weighs.
A lookup may read several holes of one joint field (a buff and two hands
held as one field of legal triples): it is a lookup on that field.
`--summary` names a derived key `sum(F1,...)` after its fields.

*Measurements* (one core, `--no-cache`; browser: the browser build of the
compiler under Node, peak resident memory of the process).
`models/test/derived_key.pl`: 951,760 table bytes and 22.5 s (288 MB)
without derived keys, 43,024 bytes and 2.0 s with them; its combat case
goes from 10,368 entries (attacker's class, level, gear and buff, the
victim's class, level, gear, buff, hit points and facing) to 288 (the
victim's buff, hit points and facing, and the sum). Pipeline as it is:
the snake's bite and the runner's cut are keyed on sums (the bite from
21,504 entries a direction to 1,344), the module behaves the same
(`tests/test_derived.mjs --per-alt=50`: 2,205,000 pairs and directions),
2,058,736 table bytes against 2,060,608, 127 s against 143 s natively
(499 MB against 871 MB), 138 s against 149 s in the browser (0.88 GB
against 0.87 GB). Three of Pipeline's queued requests, tried on copies of
the model (not committed), each on the last:

| Copy | Raw keys | Derived keys: native | Browser |
|---|---|---|---|
| a shield (now carried, 16 objects) counts in either slot | over the inference budget (bite keyed on 388,416 tuples) | 135 s, 742 MB; bite 4,032 entries | 146 s, 0.81 GB |
| the bite also reads the victim's facing (-1, -2), turns it to face the snake (0.8) and makes it berserk if unbuffed (0.8) | table over budget (1,553,664) | 159 s, 913 MB; bite 16,128 entries | 173 s, 1.36 GB |
| a runner attacks the runner it faces (attack against defense, facing, the same follow-ups) | table over budget (10,061,824) | 161 s, 927 MB; attack 2,816 entries | 176 s, 1.51 GB |
| the same attack driven by the `use` key (`pressed/3`) | game layer out of an 8 GB stack after 886 s | 146 s, 938 MB; game layer 9.4 s | 162 s, 1.31 GB |

The last row's attack had failed in the game layer, which worked out the
character's keys by running the clause on each of the runner's 768 key
classes with the victim unbound, so that the body enumerated every
victim it could make; it now follows the clause's own classes and sums
(see "Games", character keys), and the runner's `use` key is found in
the attack in each direction in about 1.2 s. The bite of the second row
agrees with the reference on 16,000 sampled (head, runner, direction)
triples. Two shields count twice (each slot is a lookup).

`models/test/hands.pl` (`tests/test_hands.mjs`) has the runner Pipeline's
queue describes next ("Hands, classes, pushable crafting"): a buff and two
hands as one joint field of 2,556 legal triples (12 bits, its true
radix), a class, a level, an impulse and hit points. The attack between
runners, driven by the `use` key, sums lookups on both runners' triple,
class and level and is keyed on the sum and the victim's hit points (60
entries a direction; on raw keys it would be 5,017,448,448), drinking the
potion in front keys on the triple (2,556 values, 23 to 54 classes), and
digging with a pick-axe reads the dominant hand (2 classes). It compiles
in 37 s (713 MB; analysis 22 s, game layer 10 s) natively and in 38 s (0.55 GB) in the browser.

**The storage/work curve.** Tabulating every ordered state pair is one end
(O(S²) rows); straight-line tests with no tables is the other. Between them,
the merge cap trades table memory for instructions. `make spectrum` builds
`cavern_large` at several caps, with and without classes:

| Build | Units | Table bytes | Worst case | Mean (measured) | p99 | M attempts/s |
|---|---:|---:|---:|---:|---:|---:|
| no merging, classes | 24 | 21,088 | 616 | 308 | 472 | 38.2 |
| cap 64, classes | 16 | 26,400 | 551 | 314 | 420 | 40.7 |
| cap 256, classes (default) | 15 | 47,968 | 534 | 312 | 419 | 40.8 |
| cap 1,024, classes | 12 | 157,752 | 530 | 304 | 426 | 36.3 |
| cap 4,096, classes | 9 | 794,528 | 513 | 294 | 439 | 40.3 |
| cap 4,096, no classes | 10 | 781,744 | 502 | 289 | 418 | 41.0 |

For this model the curve is flat: a 37-fold range of table memory moves the
worst case by 18% and the measured mean by 6%, and throughput not measurably
(run-to-run noise is about 10%). The mean is dominated by the fixed 183
instructions of bond choice, RNG and update, so that is where further gains
are. Classes matter most for rules that inspect fields coarsely, which this
model has few of; the default cap is 256 entries per unit.

**Code generation** (`lib/rd_codegen.pl`, `lib/rd_wasm.pl`). Each unit is a
straight-line block: remaining mask tests, key extraction, a row-total skip
(`u >= total` means nothing in the row fires: subtract and move on), then a
scan of at most one row and, if a unit has several copy programs, a
`br_table` to the right one. `run(n)` uses two splitmix64 draws per attempt:
x and y from the two halves of the first by multiply-shift, the direction from
the low half of the second and `u = M (r >> 11) 2^-53` from its high bits (the
overlap moves outcome probabilities by under 2^-32 relative). Neighbor
coordinates wrap by compare-and-subtract, with no integer division. Von
Neumann, hexagonal (axial) and Moore neighborhoods are runtime options.
Physical time is `attempts / (bonds × M)`. Keys are bounds-checked, so even
illegal state codes cannot read outside the tables.

**The pair program** (`lib/rd_ir.pl`). The attempt function, its
enumerating twin and the direct kernel's pair total are built as one
program for a small register machine and then lowered to WebAssembly. The
machine has no calls and no loop but the walk of a row, which the table
bounds. Registers r0 and r1 hold word 0 of a and b, r2 the uniform u, r3
the key, r4 and r5 the current entry and the row's end. Statements:

| statement | meaning |
|---|---|
| `switch(e, labels, default, arms)` | run the arm the integer e selects (the tag dispatch, the choice of a copy program) |
| `unit(pu, mode, body)` | a scope; `exit` leaves it |
| `guard(src, m, v)` | leave the unit unless `src & m == v` |
| `key(e, check)` | r3 := e; leave the unit if r3 is past the table (when the components can form such a key) |
| `row(rb)` | r4, r5 := the bounds of row r3 |
| `walk(stride, maxrow, s)` | s for each entry of the row, at most maxrow times |
| `draw(rate, fire)` | u := u - rate; fire if u < 0 |
| `if`, `set`, `store`, `ret`, `value` | the usual |
| `effect(kind, prog)` | a service of the kernel on firing: meters, cursors, bond partners, clock resets |
| `scope(s)`, `exit_unless(c)` | a path of a unit of code: leave the scope unless c |

Expressions are typed integer and f64 trees: constants, registers, fields
of a or b, ALU operations (WebAssembly's add, sub, mul, and, or, shifts,
comparisons, conversions, select), table loads (`cmap`, a class map;
`dtab`, a derived key's per-field table; `totals`, row totals; `ltab`, a
leaf table of a unit of code, a power of two entries with its index
masked), the
current entry's fields (`ent`), the kernel's time functions (`trig(sin,
m)`, globals), intrinsics (`call(0)` the uniform generator, `call(23)` a
time-dependent rate now) and `pmap`, a carried port's 4-bit code that can
veto the outcome. `ranged(R, field)` records that a legal state's field
holds a code below R, for the analyses. A unit is its guards, its key, the
row skip, the row and a walk of draws.

The lowering is exact. Every model the browser check builds
(`node tests/test_web_compiler.mjs --all`) and the Makefile's variants
(worlds, epochs, basis, wide, aligned, profiling builds), 216 builds of
which 157 compile and 59 are rejected alike, give `model.wasm` and
`model.json` byte-identical to those of the code generator before the IR.

*Bounds.* M is computed by interval analysis over the program on every
compile. A cell is abstracted by the bits of its word 0 that are known,
an integer expression by its set of values or "any": a field by the codes
its unknown bits allow (below its radix), a table load by the image of its
index set, sums and products elementwise; a guard whose known bits
disagree excludes its unit. A unit's hazard is the largest row total over
its key's set (a table load's interval is the table's exact maximum), a
group's the sum over its units, a switch's the largest over the arms it
can reach. Rates of one row share the time t: in the peak domain a row's
total is the largest value their sum takes over t (the harmonic peak, the
largest knot); in the plain domain each rate is its own interval. M is
the analyser's bound or the peak hazard with nothing known, whichever is
smaller, and equals the planner's group bound to the last bit (checked on
every compile). Each top-level alternative's bound is the plain hazard
with a's tag known. The per-state clock bounds and direction bounds keep
their fast tabulation; `--ir-check` runs the analysis key by key against
it (in `make test` on ten models). Over the 97 bundled builds with clocks
every bound agrees, except keys where a derived key component reads a's
known fields: the tabulation maximizes over a derived component as over a
field of b, and the analysis there is tighter (`test/derived_edges`: 12 of
19 keys, 2.982 against 2.993 for one).

*Certificate.* The worst case and the typical attempt (the layout's cost
model) are a pass over the program's units: for each, its prefix, the
walk's step before and after the draw, the costliest path through its
fire and its longest row, each the instruction count of its lowering.

*Analyses that still read tables.* Mean field and the pair approximation
read the cases' rows; on the IR they would evaluate the program on each
pair of their classes' states (the enumerate entry does this). The game
layer's key analysis asks which rows depend on key indicators; on the IR
it is a dependence analysis of which rate expressions reach the indicator
intrinsic. Output legality is checked on tabulated outcomes; on the IR it
is the range of each output field's expression, by construction for
copies and stored codes. The clock refinement and direction tables read
the units' rows directly. The conformance check (`--check`) already
compares the enumerate entry with the reference.

*Dispatch as rewrites.* The walk over a pair's applicable units is an
inverse-CDF scan, the same in any back end. The law depends only on which
interval of [0, M) u falls in, so ordering units by expected rate, leaving
a group when u exceeds the largest total its units can offer (a guard on a
table of group totals), and a binary search on cumulative totals in place
of a walk are rewrites of a switch arm that keep the law. None is
implemented yet.

**The code lowering** (`lib/rd_lower.pl`; `--lower=table|code|auto`,
`--lower-lines=L1,L2`, `--lower-above=N`). A clause body becomes code of the
pair program instead of a table. The table lowering runs the body for every
tuple of its key fields; the code lowering runs it once, with the key fields
symbolic. A field of integers is a symbolic integer (an i32 expression, the
field decoded, and the set of values it can take); any other field of at
most 65,536 codes is a symbolic enumerated value (its code and the values
of its codes); a larger field is a symbolic union (the input and the bits
it occupies, its codes never listed); a joint field of at most 256 tuples
is split into the arms of a switch on its codes, and a larger one is an
enumerated value of its tuples, each hole a table over its code. The body
is interpreted goal by goal:

- `X is E` gives an integer expression with its value set, or an f64
  expression with its interval; a subexpression with `exp`, `log` and the
  like is tabulated over its operands' values (the stored doubles are
  Prolog's);
- a comparison the value sets do not decide branches into two paths, the
  condition and its negation;
- unifying with a constant adds the equality; with a pattern, a guard on
  the matching codes, and the pattern's variables become tables over the
  code. A symbolic union is compared whole, its 64-bit code against a
  constant's or another union's; matched against a pattern, it tests its
  tag, a path for each alternative the pattern's functor can name, and
  each field of the alternative becomes a symbolic value in turn (an
  integer, an enumerated value or a union again). So a clause keyed on a
  whole neighbor (the snake head's stall clause with a six-slot bag reads
  a neighbor of 2,684,354,544 codes) lowers to a test of the tag and of the
  few fields its patterns name. `==`, `\==` and `\=` between terms of
  different functors are decided without splitting either;
- a model predicate called with symbolic arguments is a leaf function when
  it has at most one answer (as a set) for each combination of their
  values: its outputs are table loads, and a table of flags guards the
  combinations with no answer. An if-then-else's condition and a negated
  goal become tables of the goal's first answer. Past a guard on a table of
  one argument, the argument has only the values the guard lets through
  (so an output it reaches is checked against those). Other calls are
  interpreted clause by clause, and as a last resort their arguments are
  split, a path per value.

A unit of code is its tests, the key of its split fields, a skip (u at or
past the unit's bound B: u less B, leave), a switch to an arm, and
`return 0`. Each path of an arm is a scope: its steps (registers set,
guards that leave the scope), a flag, its outputs, the set-semantics checks
and a draw of its rate. The unit offers the mass B, so u below B that no
draw takes ends the attempt with nothing, and each outcome still fires with
probability rate / M.

*Set semantics.* Two paths give the same answer only if both can hold.
They are proved distinct when a guard of one contradicts a guard of the
other on the same expression, when their outputs differ in a bit neither
computes, or when their constant rates differ; otherwise the later path
checks at run time that no earlier path whose flag is set gave the same
outputs and rate.

*Bounds.* A path's rate interval comes from its operands' sets and
intervals (a table load's range is the table's). Where the input fields an
arm's paths read have at most 4,096 combinations of codes, the arm is run
on each at compile time (its steps, the set-semantics checks and each
rate, a rate with indicators at its upper end) and its bound is the
largest total of the paths that fire: the largest row total of the
table lowering, the illegal combinations only adding candidates.
Otherwise an arm's bound is the largest sum of its paths' upper ends over
the assignments of the input expressions the paths test against
constants, so exclusive paths are not summed. M, the alternatives' bounds and the clock and direction bounds see
a unit of code as offering B whatever its key; a per-state bound is capped
by its alternative's.

*Legality and exactness.* Each output field's value set must lie in its
type (its code is computed from the value or the source code, through a
table where the codes differ), else the clause is tabulated. A copy into
a field of another type (a runner's hit points 1 to 2 when down, 1 to 3
when up) is re-encoded through a table of its values; a joint output
field whose holes are symbolic is a table over their combinations, each
of which must be one of the field's tuples. Integer and IEEE arithmetic
run in the order of Prolog's `is`, and transcendentals are tables of
Prolog's doubles, so rates are the table lowering's to the bit.

*Rates with key and idle indicators.* A rate that reads `key/2` or
`idle/1` is an f64 expression over the indicators (`ind/1` in the pair
program: the site's indicator mask, read as the kernel's rate expressions
read it) and the path's symbolic values, the same tree of operations as
the term, so the doubles are those the table lowering's thinned
expression gives at that moment. The path draws that rate directly, no
thinning needed. With latest-held keys the unit's bound is taken for
each key value (the arms run with the indicators set as at that value, or
the interval of each rate there, each symbolic value carrying its own),
a leaf table the skip reads at the site's value, so the unit offers the
mass of the key held; with independent keys its upper end (each indicator
1) counts. An outcome whose rate reads a key releases the cell's latched
taps, as in a table. The expressions, with each value a path computes at
its bound, join the model's rate expressions, so the kernel treats the
model as time-varying (thinned, never the direct kernel) and the keys get
their bits in the mask.

*Choice.* A model can ask for these options itself, `compile_option(lower(auto)).`
(any of `lower/1`, `lower_lines/1`, `lower_above/1`), which the command
line overrides; the viewer's compiler then compiles it the same way.
`--lower=auto` tries the code lowering on a clause whose table
on raw keys would have more than 4,096 entries (`--lower-above=N`),
within 64 inferences per raw entry (between 1 and 64 million, a tenth or
so of what tabulating takes; forced, 64 million), and
keeps it where its paths are few for its table: at most one path for
every 256 raw entries, or any number past 65,536 raw entries.
A clause whose table passes the budget only once the fields it cannot
copy become keys, or whose tabulation passes the compile's inference
budget, is lowered after all. Before tabulating, the raw size is all that
is known; classes and merging often make the stored table far smaller,
and a unit of code is not merged, so a clause with many paths (Pipeline's
clauses that read a runner's kit through several lookups have a path for
every 16 to 20 raw entries) keeps its table. Clauses with bonds,
time-dependent rates and states over 64 bits are tabulated. With units of code
`--check` is skipped; `--vectors` and `tests/test_wasm.mjs` compare the
module with the reference, and `tests/test_lower.mjs` compares two modules
pair by pair (enumerate, pair totals, and attempt swept over u).

*Results.* With every clause forced to code where it can be lowered, 22
bundled models (rps, cavern_tiny, cavern_large, excitable, decay,
runtumble, counter, foodweb/web, bench/fire, the games dungeon, gems,
keys, snake and sokoban, and test models for headings, walkers, hands,
clocked keys, derived edges, tickers, chains and cursor effects) give the
tables' outcomes for every pair (or 40 states drawn per alternative), with
M equal on 18 and looser on rps (2.72 against 1.37), cavern_tiny (1.55
against 1.45), cavern_large (2.35 against 2.25) and snake (2,400 against
1,600): a unit of code offers one bound for all its keys, where a table
offers each row's. `models/test/derived_key.pl` with all its fights in
code: 13,424 table bytes against 43,024 with derived keys and 951,760
without, M 3.81 against 4.07 for both (the four directions' units of
code exclude each other, and the exact largest pair total is 1.91), 2.0 s
against 1.7 s to compile (1.7 s and
0.18 GB in the browser's compiler), worst case 2,543 instructions an
attempt against 1,403, and a mean of 199 to 300 against 198 to 254 on
`tests/perf.mjs`'s trajectories. A copy of Pipeline whose runner fights
turn the victim to face its attacker (the three fight clauses, constant
rates, keyed on both runners' kits, levels, factions and the victim's
pose and hit points; 25,165,824 raw entries each) compiles with tables in
232 s, 2.18 GB and 8,817,640 table bytes, and with the three clauses in
code (54 paths, 1,237 leaf entries each) in 176 s, 1.46 GB and 3,077,608
bytes; in the browser's compiler 258 s and 1.61 GB against 185 s and
1.57 GB. The outcomes agree on 845,000 sampled pairs and directions and on
80,000 random pairs of runners. Its worst case rises from 21,209 to 34,050
instructions an attempt; the mean on random boards is unchanged (1,680 to
1,960 instructions) and the largest attempt seen rises from 2,215 to
6,157.

*What the code lowering does not do yet.* Time-dependent rates, bonds and
states over 64 bits stay in tables. A unit of code offers one bound for all
its keys, is not merged, and is copied for each direction under r/6. With
exact arm bounds, M with every clause in code equals the tables' on snake
(1,600, where the assignment rule gave 2,400) and is lower on gems, dungeon
and pusher, and stays looser on rps (2.72 against 1.37), cavern_tiny and
cavern_large, whose tables merge units that code keeps apart. Its code is
large: with a few hundred Pipeline clauses lowered the module writer runs
out of its 1 GB stack.

**Wide cells and the cell layout** (`lib/rd_type.pl`, "Layout";
`lib/rd_codegen.pl`, "Wide cells"). A state of W bits takes ceil(W/64)
words of 64 bits. Where its fields go is the layout, chosen per model:

* *packed*, the default. A type of at most 64 bits keeps the layout type
  inference makes, the fields one after another after the tag, so every
  such model compiles byte for byte as before. A wider type puts each
  field in the first word with room for it, in field order, so that no
  field straddles a word boundary; a nested union wider than a word starts
  a word of its own and is laid out the same way inside. This takes the
  fewest words a no-straddle layout can.
* *aligned*. Each field sits in a slot of 8, 16, 32 or 64 bits (its width
  rounded up) at a multiple of the slot's size, so that a key on a field in
  a word past the first is one narrow load (`i32.load8_u` of its byte, say)
  instead of a 64-bit load, a shift and a mask. It takes more words.

Word 0 is special. The kernels hand word 0 of A and B to `attempt` in
locals, and every per-cell table reads word 0 alone: the bond ports and
their legality test, the classes of declared clocks, of `dir/3` and of site
reactions, and the default clocks' per-state bounds. So word 0 holds an
alternative's ports and the fields `cell/1` correlates with them first,
packed under either layout; then the fields those tables read, which
`rdc.pl` finds by compiling the tables against a first layout and laying
the type out again with them in word 0 (`word0_fields/3`; a field that
cannot fit there is an error). The default clocks' classes simply read
word 0's fields and take the largest bound over the rest, which is valid
for any bound. In a model with `r/6` word 0 keeps bits 61 to 63 for the
direction, and in a model with bonds bit 63 (a port encoding that cannot be
written sets it, and the legality test rejects it).

The grid holds a wide state in planes: word 0 of every cell where the grid
always was, then word 1 of every cell, and so on, each plane `cells * 8`
bytes after the last. `attempt` reads the other words of A and B from
memory, at an address in a global for each (word w + 1 a stride after word
w), which each kernel sets before it calls `attempt` and which a call from
JavaScript points at two cells of scratch (`set_cells`). Mask tests split
into one test per word; a key component reads one word (a component that
merging made span two words, by joining fields across a boundary, is put
together from both); copies go word by word, a copy of a whole state or of
a field wider than a word cut at the boundaries. An outcome stores C's and
D's other words after the rest of its table entry, and `attempt` writes
them to scratch beside the two words at 0 and 8; a kernel that fires the
outcome stores them to the grid. Relative outcomes add a copy to its word
alone, modulo 2^64, so a stored offset keeps each word's own value: where
subtracting the copied value borrows from the word above, the borrow is
given back there (`rd_units`, `rel_sub/4`). The event kernels compare every
word when they decide whether a cell changed (a declared clock restarts on
any change, and the direct kernel's pair totals read every word); the sum
kernel compares word 0 only, since a cell's bound reads only word 0. The
legality test of a model with bonds reads word 0, which holds the ports and
every field correlated with them; the fields elsewhere hold codes of their
type, which tabulation and copies keep, as they keep bits above a payload
at 0, so an outcome whose ports change is legal exactly when word 0 is.
Site reactions on a state of more than 32 bits store each outcome's program
bits apart from its code, which then takes whole words (a long entry: the
rate, the program bits, the expression index if any, the words), and their
copy programs run word by word (`site_copyl`); the 32-bit limit on site
reactions is gone with it. A site outcome is thinned against its time
function only when some site rate depends on time: the attempt once
decided this by the entry's size, so on a long entry with no expression
index it read the new state's first word as one and dropped every site
outcome whose new state had nonzero low bits (Pipeline's site reactions
stopped when its last time-dependent one went;
`models/test/site_long.pl`, `tests/test_site_long.mjs`). Neighborhood rules and site reactions on a
spike basis are rejected for wide states. On the JavaScript side
`sim.grid()` of a wide state is a view whose elements are the cells'
BigInt codes, put together from the planes on read and split on write;
`outcomes`, `attempt` and `pairTotal` pass the extra words through the
scratch cells; `gridBytes` and `setGridBytes` save and restore every plane
(the sandbox's saved worlds use them). Decoding, `typeCodes`, the game
layer and the script interpreter read codes as BigInts and need nothing
else.

`models/test/wide_state.pl` is the test model: walkers of 11 fields (84
bits, two words under the packed layout, three under the aligned one)
that step, eat, heal, pay, dig, fight by rank and are promoted, rules that
read and write fields in both words, a chain of bonded segments, and two
site reactions, one of which copies a walker's fields in both words.
`models/test/wide_clocked.pl` adds declared clocks whose classes read the
rank, which then moves to word 0. `models/test/wide_game_words.pl` is the
game of `wide_game.pl` with a player of 66 bits. `tests/test_wasm.mjs`
checks each sampled pair's outcomes against the reference, and
`tests/test_wide.mjs` runs boards under every kernel (uniformized,
clocked and direct, which run site reactions, and the declared clocks'
event kernel), checking that every cell stays a state, that the fields
that only move (id, badge, experience; across both words) stay with their
walker, that ranks only rise and that every bond's two ports point at each
other, and that the kernels' mean counts after one time unit agree within
sampling error (40 runs each). `tests/test_game.mjs` plays the two-word
game to its end. Compiling `wide_state.pl` takes 28 s with the layout
forced and 75 s when the compiler chooses it (below: it builds the module
under both layouts, then again under the one it keeps, mostly from the
compile cache).

*Choosing the layout.* Wide cells and the layout choice are off by
default: a model wider than 64 bits is rejected unless compiled with
`--wide`, and the layout is packed unless `--layout=aligned` forces the
other or `--layout=auto` lets the cost model below choose. Both stay
opt-in until a model needs them: no bundled game is wider than 64 bits,
and aligned has not beaten packed on any model measured. Packed is plain
bit fields (each field takes the bits of its value count rounded up to a
power of two); mixed-radix packing of the cell code is not implemented,
though the tables index fields by their true radix. Under `--layout=auto`
a type of at most 64 bits keeps the packed layout without trying
another: in one word the aligned layout has the same instructions
or more (its byte loads help only past word 0, which is in a local). A
wider type is built under each layout and the cheaper by the cost model is
kept, the packed one unless another is cheaper by 3%:

    cost = I + 16 (K - 1)

with I the instructions of a typical attempt counted on the emitted code
(the per-attempt overhead of the main certificate's kernel, the dispatch,
and averaged over the dispatch groups every unit's prefix plus one unit's
first entry and fire, averaged over the group's units: the certificate's
counts, on the common path rather than the worst one; it counts the extra
words' loads, stores and change checks), and K the words. The second term
is the memory a word adds: another plane, so another cache line for each
of the two cells an attempt reads. It was calibrated by running forced
layouts under `tests/perf.mjs` (128x128, uniformized kernel, 60 sweeps a
window, three initial conditions, four repeats; one core):

| Model | Layout | Bits | Words | Measured instructions/attempt | M attempts/s |
|---|---|---:|---:|---:|---:|
| `test/wide_state` | packed | 84 | 2 | 366.6 | 38.5 |
| | aligned | 132 | 3 | 372.7 | 35.3 |
| `test/hands` | packed | 25 | 1 | 331.8 | 37.5 |
| | aligned | 66 | 2 | 332.2 | 36.1 |
| `games/pipeline` (clocked kernel) | packed | 22 | 1 | 1,725.9 | 7.3 |
| | aligned | 50 | 1 | 1,815.0 | 7.2 |
| `circuits/circuits` | packed | 21 | 1 | 351.8 | 46.6 |
| | aligned | 42 | 1 | 351.8 | 46.6 |
| `cavern_large` | packed | 19 | 1 | 323.6 | 40.8 |
| | aligned | 51 | 1 | 323.6 | 43.2 |
| `test/wide_game` | packed | 18 | 1 | 203.7 | 70.3 |
| | aligned | 30 | 1 | 203.7 | 68.9 |

Time per attempt follows the instruction count at 0.061 to 0.083 ns per
instruction across these models, and repeated runs of one build differ by
up to 6% (the identical instruction counts of `cavern_large`,
`circuits` and `wide_game` under both layouts bound the noise). A word
more costs what its loads and stores add, which I counts, plus a residual:
on `wide_state` (two words to three) 9.1% more time against 1.7% more
instructions, about 18 typical-attempt instructions per word beyond those
counted, and on `hands` (one to two) 3.9% more time against 0.1%, within
the noise. 16 instructions a word is the round figure between them, about
1.2 ns. Under this model every bundled model keeps its packed layout
(none is wider than 64 bits, and their modules are byte-identical to the
previous compiler's), and the wide test models keep the packed layout
too: `wide_state`'s aligned layout costs 9% more by the model (909.5
against 850.3 instructions and a third word) and 9% more measured;
`wide_clocked`'s ties within 3%. So no model now gets a layout other than
packed, and the aligned layout's byte loads have not paid for its extra
words on any model measured; it stays a candidate for a model whose keys
read many byte-sized fields past word 0.

When the chosen layout takes more than one word the compiler warns with
the width, the words and the reason; where it chooses another layout than
packed the warning gives the estimated speedup:

    warning: the state takes 84 bits in 2 words of 64 (layout packed): the fewest words; the cost model rates the others no cheaper (relative cost: aligned 1.09)

`tests/test_layout.mjs` compiles a model both ways and checks that the
two modules give the same outcomes for every pair of states (each state
carried from one layout to the other field by field) and the same pair
totals: all pairs of `cavern_tiny` and `chain` (bonds), states drawn per
alternative from `cavern_large`, `hands` (two words aligned, with site
reactions) and `wide_state` (two words against three).

**Certificate** (in `model.json`). The worst-case number of wasm instructions
executed by one attempt is computed over the pair program's units (above),
counting each statement's lowering: for the
costliest dispatch group, every unit's prefix plus one full row scan and the
costliest fire, plus the fixed per-attempt overhead of `run` (bond choice,
both RNG calls, the update). There is no runtime
recursion or allocation, and scratch memory is 16 bytes. Budgets on table size
per case, total table size and state width are enforced before any enumeration,
and an over-budget program is rejected with the clause, its key fields and their ranges.

**A staged, cached build** (`lib/rd_cache.pl`). Most of a compile is work
whose result depends only on a small part of the model, so it is looked up
before it is done. The analysis of each source clause (its unfolding and
its cases) is keyed by a hash of the clause without its number and line
(the cached cases name both relatively), the helper clauses its body
reaches through the call graph, and the model's context: the cell type,
the `cell/1` clauses, the world, the time bases and the options. The
compression of each unit and the merging of each dispatch group are keyed
by the units themselves; the per-state clock bounds of each alternative by
its units and clock classes; a clause's effect on a character's keys by
the clause, its helpers, whether derived keys are on and the character's
states; a gamma quantile table
by its shape. Every key also holds a hash of the compiler's own sources,
so a changed compiler never reads an old entry. Layout and code generation
(the link) always run. The cache lives in memory for as long as the Prolog
process does, which in the browser is the compiler's instance, from one
edit to the next; natively it is also a file for each output directory,
`out/.rdc-cache/HASH` (so a build into `viewer/models` leaves nothing
there), read entry by entry at the start and written at the end with the
entries the compile used (so it holds one model's entries and does not grow
from compile to compile), and the viewer's worker saves the same file in
IndexedDB, so that a reload recompiles from it. `--no-cache` turns it off. An r/5 clause is the same
in every direction, so with r/6 it is analyzed once rather than once per
direction. Editing one rule re-analyzes that rule (in each direction, for
an r/6 rule) and re-merges the dispatch groups its cases reach. Editing a
helper re-analyzes the clauses that reach it. A result taken from the cache
counts the inferences its computation counted toward the compile's budget,
so whether a model compiles within budget does not depend on what the cache
holds. Entries are kept serialized (`fast_term_serialized/2`, about a third
of their size as terms), and an entry the compile does not use, one read
from the file included, is dropped at its end.

Editing `cell/1` changes the cell type, and with it every code and every
clause's key. What a body gives for given inputs rarely changes with it,
so each clause's tabulations are also kept as terms, under a key that
leaves out the cell type and `cell/1` (it holds the clause, the helper
clauses it reaches, the world, the time bases, the bond declarations and
the options): for each case, known by the clause with its patterns as
matched (each field a hole) and which holes are keys and which pass
through, the outcomes the body gave for each tuple of key values, and the
inferences each run took. When a clause's entry misses, its cases are made
again under the new cell type, and the body runs only for the tuples it
has not seen, the new values of a field it reads; matching, classifying
and encoding run as in a cold compile, so the result is the same. A reused
tuple's inferences count toward the clause's limit and the compile's.
Compressing a unit and merging a group read the cell type only for the
layout of the outputs they relink (the tag width, each field's offset and
width), and are keyed by that; so are a character's representative
states, by the cell type, `cell/1` and the helpers it reaches, and its
keys by the states alone. On Pipeline, adding a fixture value re-runs the
body for 912 of 285,679 tuples.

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
It colors cells with the model's `color/2`, initializes from `init/2` (or
uniform legal states, or clumps), paints with a brush or a spray (cells
scattered in the disc at a set rate while the pointer is held; shift-click
picks a cell's state), decodes the state under the cursor, lists the
commonest colors, shows the kernel in use, and with "measure" checked swaps
in the profiling build and plots the live instruction histogram against the
certificate. Models with at most 24 states offer every state as a brush.
Speed is set in sweeps or in simulated time units per second; the forest-fire
model (`models/bench/fire.pl`) starts in time units, since its attempts stand
for very different spans of time under different kernels. Serve the directory
over HTTP (`python3 -m http.server`) to use it locally.

`tools/demo.sh MODEL.pl [rdc options]` compiles any model into
`viewer/models/local/` (untracked), lists it first in the model menu, and
serves the directory (`PORT`, default 8000; `PACE=time` for time units).

### Editing and compiling in the browser

"Edit model source" under the board opens the model's Prolog. "Compile and run"
(Cmd/Ctrl-Enter) compiles it in a Web Worker with the same compiler, on the
WebAssembly build of SWI-Prolog in `viewer/compiler/` (about 2.2 MB gzipped,
downloaded the first time the editor opens). If the state space and world are
unchanged the board carries over and simulated time restarts; otherwise the
board resets. Rejections and syntax errors appear under the editor. "Stop"
ends a long compile. `make web-check` runs every model through the browser
compiler and compares it with native `swipl`: `model.wasm` must be byte-identical
and `model.json` equal up to how SWI-Prolog versions spell floats.

### Animation

When cells are drawn as tiles (icons, a view, or sight), the viewer animates
what it can infer from one frame to the next, and nothing in the simulation
changes for it: an icon that leaves a cell and appears in exactly one
neighboring cell slides there, and an icon whose angle (`icon/3`'s
`face/1` and `turn/1`) changes turns. "The same icon" means the same art and
color in the state's first icon, so a move that also changes the state (or
its other icons, such as a runner's pointer and hit points) still slides.
Moves it cannot pair up (several hops between frames, crossings, a change
of icon) jump as before. The "animate" box turns it off, as does the
browser's reduced-motion setting.

A slide lasts until the icon can next move, when the simulation knows that.
A cell whose state has a clock declared waits out the clock's delay after
it enters the state, and then, armed, attempts after exponential gaps at
its bound (see Per-cell clocks). In a game, a slide into a cell whose delay
is running takes the time from now to the end of the delay (the cell's
leaf in the event tree, read by `Simulation.pendingClock(i)`, which draws no
random numbers and builds nothing, so it changes no trajectory), plus the
mean gap of its first attempt and one game tick, and it moves at constant
speed. The next step then comes as the slide ends: a Pipeline runner
holding an arrow (a delay of Gamma(1000, 1/6 s), within half a percent of
167 ms, and first attempts a fraction of a millisecond after) moves
continuously at 6 cells a second instead of sliding and stopping. If the
game runs slower than real time the slide stretches with it. An icon that
steps into a cell a timed slide has just left (a snake's body behind its
head) slides with it; every other slide takes 90 ms and eases out.

Camera: a view's camera eases (80 ms) toward where the followed
character's icon is drawn, slide included, so it moves with the slides. When
the character moves along a straight line that its steps only approximate,
as a line drawn on a grid does, the camera follows the line itself:
* the goal line: walking to a goal (tap to go, `models/lib/goto.pl`, whose
  `route/6` keeps nearest the straight line to the goal; or the sandbox's
  tap goal), the camera sits on the straight line from where the walk set
  off to the goal, as many steps from the goal as the icon is (the world's
  distance: the larger coordinate on the Moore world, their sum on the von
  Neumann world, hex distance on hex). A detour round an obstacle (the icon
  more than 1.6 cells off the line) starts a new line from there;
* the drift line: the model's drift table (`game.drift`, below) gives the
  character's state, with the latest key its terminal holds (else no key),
  either a line, the drift v per move and the offset c from its cell to the
  line as it arrives, or an expected displacement. On a line the camera
  sits at c - v (1 - e) from the cell while the slide into it runs
  (progress e), a point that advances by exactly v a move from the first
  step, whatever the period (a 7:24 slope included); with an expected
  displacement it leads the icon by it. The point is weighted toward the
  icon from 1 cell away and dropped past 2, so a forced turn (a bounce)
  moves the camera off the line until the new state's entry takes over;
* the cycle line, for what the table does not cover: when the last steps
  repeat with a period of 1 to 6 seen twice running (north, north,
  north-east, ...), the camera sits on the line through the mean of the
  last period's positions, which advances by exactly the mean step per
  move. It needs no knowledge of the program, only the moves.
Once the character stops (150 ms after a slide ends with no next step; 400
ms on the drift line, whose next step can come a little late when the
game's ticks fall behind) the camera eases back onto the icon.

#### Static drift: where movers go in open space

`lib/rd_drift.pl` predicts from the rules, at compile time, where every
mover goes when nothing is in its way, and writes it to `model.json` as
`game.drift` (games only; `model.wasm` is unchanged by it):

* **Movers and groups.** A pair reaction moves its initiator when the
  target's new state has the initiator's functor and the initiator's own
  new state does not (`pj(...) + X => Y + pj(...)`), or when it swaps. The
  initiator patterns of the move clauses are merged by least general
  generalization while they unify or share a shape (functor, and the
  functor of each compound argument): each merged pattern is a group
  (`pj(_, go, _, _, _)`; a snake's `hd(_, go, ...)` and `hd(_, veer(_), ...)`
  are two). A state no group matches (a stalled projectile) has no entry.
* **Free space.** Every neighbor holds one atomic state (Pipeline's
  `floor`), the one that lets the most groups move. A state's transitions
  are the moves and in-place changes its pair reactions give against it in
  each direction, and its site reactions, each rate an expression over the
  key indicators, evaluated with no key held and with each key alone held
  (the latest-held-key semantics). An in-place change of functor (a snake's
  head with floor where its body should be would become a lone head) and a
  transition out of every group (a projectile falling, a death) are left
  out.
* **Motion fields.** Of a group's variables, the motion fields are the
  least set such that varying any other one (the rest fixed, the state
  legal) never changes the state's jump probabilities, to 0.001, to each
  pair (direction or none, the next state's group and motion fields), in
  any scenario; a state that cannot move in a scenario matches anything
  there, so a field that only stops a mover or scales its speed is not one.
  The set is a fixpoint over a moving base state (a character's starting
  state where one fits) and the base with each motion field varied, on
  domains read from the cell type; whole states are never enumerated. A
  group whose motion fields have more than 1,024 combinations keeps those
  with the fewest values that fit and takes the rest from the base.
* **Chains.** Over motion keys each scenario gives a Markov chain. A key
  whose chain is deterministic follows a path into a cycle (or to an end):
  its entry is the line, v = the cycle's steps summed over its P moves and
  c = the mean of p_m - v m over them (p_m the position before move m),
  carried back along the path by c_prev = c_next + step - v. A stochastic
  chain's entry is the expected displacement over 0.4 time units, solved
  from du/dt = mu + Q u by 64 steps of RK4 in plain IEEE arithmetic (so the
  browser's compiler writes the same numbers), a declared clock's mean added
  to each state's holding time.

The table: `{horizon, scenarios, entries, rows, table, kinds}`. `table` is
a keyed table (as `view/2`'s, `runtime/rd_keyed.mjs`) over the groups'
motion fields, its values row indices or null; `rows[i][s]` is an index
into `entries` for scenario `s` (`scenarios[0]` is `"none"`, then the keys
that change some row) or null; an entry is `{v: [vq, vr], c: [cq, cr],
steps: [d, ...]}` (a line: the drift per move, the offset on arrival, the
next period's directions) or `{e: [eq, er]}` (the expected displacement),
in the world's lattice offsets. `kinds` lists each group's pattern, its
motion fields, those cut to fit, and whether it moves in free space
(`free`) or only by its neighbors (`neighbors`).

In Pipeline the table gives lines for projectiles (rays and darts straight,
`bres` the 1:2 and 2:1 programs: `pj(bres, go, 0, 7, _)` drifts (1, -0.5)
a move with steps east, north-east), flames (straight), the snake's head
(straight on its beat; a side arrow held turns it onto the arrow's line; a
veer steps aside and goes on), the lone head and the runner (the held
arrow's line; the runner keyed by its hit points, facing and impulse), thrown
objects (straight until they land) and pushed crates, bags and swung doors
(the one cell they move). Fragments and gas get an expected displacement of
zero (they wander), and so does a shoved runner holding an arrow get the
mean of the two motions. Movement decided by neighbors gets nothing or
nothing useful: a snake's tail (it follows its body), riders in pipes (the
pipe's segments steer them; in open floor they step out), rope (hauls and
tension come from the rope's partners) and pushes (a crate moves only when
something walks into it). It adds about 15 s to Pipeline's compile.
`tests/test_drift.mjs` checks the table of `models/test/drift.pl`: the
7:24 walker's 24 phases and a Bresenham projectile's 24 programs exactly,
and a randomly veering walker's expected displacement against the closed
form of its chain and against the module run 3,000 times from each heading;
`tests/test_viewer_drift.mjs` follows the 7:24 walker on the viewer page in
headless Chrome, where the camera strays about 0.05 cells across the line
from the second step (the icon 0.88; 0.7 without the table).

`tests/test_viewer_page.mjs` plays Pipeline on the viewer page in headless
Chrome at phone and desktop widths (the status screen, the 16-cell view,
timed slides, zoom, pinch, pan and recentering, the description panel);
`tests/test_viewer_goto.mjs` walks `models/test/route.pl`'s walker by the Go
to button and cancels a walk with a key; and
`tests/test_pending_clock.mjs` checks `pendingClock` against the runner's
steps and that reading it leaves the board unchanged.

### Editor and REPL

The source editor highlights Prolog (rdc's own words, such as `r`, `cell`,
`key` and `gain`, in their own color) and numbers its lines. A compile that
fails at a line (a syntax error, or a rejection naming a clause) marks the
line in the gutter, selects it and scrolls to it; "go to line" in the message
does the same. Below it, `?-` runs a query in the browser compiler against the
model the last compile loaded, even one rejected later on (`lib/rd_repl.pl`):
the model's own predicates, the builtins a model may use, and
`channels(A, B, Ch)`, `r(A, B, C, D, R)` (the reactions as relations, summed
over clauses), `cells(L)` and `bound(M)`. Up and down recall earlier queries;
anything else (`halt`, file access) is refused.

### Painting tools

These predicates are optional display and input metadata. They do not change
`model.wasm`, its certificate or the statistical law.

```prolog
palette(sand). palette(wall).        % placeable states, in this order
tool(wall, brush).                   % brush and/or spray (default both)
tool_radius(wall, 0, 2, 1).          % min, max, default radius, first match wins
tool_radius(_, 1, 8, 4).
tool_rate(sand, 10, 500, 50).        % spray: cells per wall-clock second
overwrites(sand, empty).             % sand may replace only empty
supply(sand, 20, 2.5).               % stock 20, +2.5 per unit of simulated time
```

Defaults: the `init/2` states, plus every state if there are at most 24; both
tools; radius 0 to 32 (3); rate 1 to 10,000 (100); a particle with no matching
`overwrites/2` clause replaces anything; unlimited supply. The spec's section G
gives the exact rules.

`palette/1` limits the built-in tools to the states it lists. Beside them, a
model may write tools in Prolog: each name in `paint(Tool, X, Y) :- Body` is
a palette entry, and its body runs at each site its brush or spray covers,
with the reads and effects of a world script (all or none). The built-in
tools, with `overwrites/2` and `supply/3`, could themselves be written this
way, at a cost: a model with `paint/3` is a game (it ticks in real time and
runs its scripts in Prolog), and each site costs a Prolog call (about 0.1
ms). In `models/test/stamp.pl` a tool named `plus` stamps a plus of five
blocks, if all five cells are empty:

```prolog
paint(plus, X, Y) :-
    forall(plus(DX, DY), ( X1 is X + DX, Y1 is Y + DY, read(X1, Y1, empty) )),
    forall(plus(DX, DY), ( X1 is X + DX, Y1 is Y + DY, write(X1, Y1, block) )).
```

A stamp is best used with brush radius 0, which runs it once per click.

### Games

The game layer, like the painting tools, edits the board between simulation
slices and leaves `model.wasm` unchanged (spec section H; the design is
`rate_unification_plan.md`). The world is the board, its reactions and the
world timers. Terminals connect to it, each with a cursor, meters, a
keyboard, a memory of what it has seen and timers of its own, driven by a
person, an agent or a script. Reactions never see a terminal. They read the
keys of the terminal whose cursor stands on their source cell through
indicators in their rates, and reach terminals only through side effects.
`models/games/pusher.pl` is a playable example: arrow keys push boxes onto
goals while wanderers roam the floor.

```prolog
go(c(G, p(B, L)), c(H, none), c(G, none), c(H, p(B, L)), D) :-   % a step; the cursor goes along
    tile(G), tile(H), direction(D), gain(moves, 1), swap.
go(c(G, p(B, L)), c(H, box), c(G, wait(D, B, L)), c(H, imp(D)), D) :-   % a push
    tile(G), tile(H), direction(D), gain(moves, 1).
A + B => C + D @ R :- dir(Dir), key_dir(K, Dir), go(A, B, C, D, Dir), key(K, G), R = 8 * G.
c(G, wait(D, B, L)) + c(H, none) => c(G, none) + c(H, p(B, L)) @ 50.0 :- dir(D), swap.   % into the gap
c(G, walker) + c(H, p(_, 1)) => c(G, walker) + c(H, none) @ 1.0 :- remove(target).        % caught
character(pusher, c(plain, p(3, 3))).
spawn(pusher, X, Y) :- rows(Rows), find_in_rows(Rows, '@', X, Y).
happen(inf, world(won), 20) :- count_type(c(plain, box), 0), finish('Every box is on a goal').
happen(inf, terminal(caught), 20) :- self(T), removed(T), finish('Caught by a wanderer, with no lives left').
```

A player is a state whose rates read keys. A cursor's key state is one
value L, the latest key its terminal has active (or none). `key(K, G)` in a
reaction's proof gives G = 1 where a cursor stands and L is K, and
`idle(G)` gives G = 1 where no cursor stands, so one clause can say what a
cell does when steered and when not (`models/test/indicators.pl`):

```prolog
me + empty => empty + me @ R :- dir(Dir), direction(Dir), swap,
    ( key_dir(K, Dir), key(K, G), R = 10 * G ; idle(G), R = 0.5 * G ).
```

A key is active while held, or after a tap until the cell processes it (an
outcome whose rate reads a key fires there, releasing every latch at the
cell) or the latch expires (`key_latch(K, Ms)`, 250 ms by default). A
held key is active the whole time it is held, unless it repeats like a
keyboard: `key_repeat(K, Delay, Repeat)` (in ms, `inf` for never) makes it
latch on the press, again once held for Delay, then every Repeat, and not
be active in between; a Repeat of 0 makes it active from Delay on, so
`key_repeat(K, 0, 0)`, the default, is a plain held key. Of the keys
active, L is the one that became active last (pressed, active once held
for its delay, or latched again by a repeat). Releasing it makes the one
before it latest again, so the active keys act as a stack: hold right,
press down over it and the player walks down, release down and it walks
right again. A tap stays on the stack while it can act: until it is
processed or its latch expires, or until the game layer finds, at a slice's
start, that no outcome of the cell's bonds fires faster with the tapped key
latest than with no key, when the latch is dropped as if it had expired.
So a tap over a held arrow takes the arrow's place only while the tapped
key's rule can fire there: tapping g with nothing to take, while holding
right, leaves the runner walking right (`Game.tapUsable`, which enumerates
the cell's bonds at the two key values through the module's `set_site`;
`tests/test_latest_keys.mjs` (g) compares the steps after such a tap with
runs without its latch, and `tests/test_pipeline.mjs` (a) checks that a
Pipeline runner keeps its beat). The masks change only between slices, so
the law within a slice is untouched. A model whose site reactions read
keys keeps the older rule for its taps, since site rates are not
enumerated.
Each site has a mask that the game layer writes before each slice and the
kernel reads at an attempt's source site: a cursor stands there (bit 0), L
(bit k + 1 for key k) and, while taps are latched (bit 31), the latest
held key, which becomes L once the cell processes a key and the latches
are released (bit k + 16). The key value of a site is 0 with no cursor, 1
with a cursor and no key, and k + 2 with key k latest.

Every bound that reads indicators is taken for each key value, so it is
exact for the key a player holds rather than for every key at once. A
rate's mass in a table is its bound at the site's key value (a table of
each rate expression's bound for each value), a row's total is per key
value (one per class of values the unit's rows tell apart, three for most
units), and a unit of code offers its bound for the value. M is the largest
over the values. The clocked kernel gives each class a record per key
value and attempts a cell at its class's bound for its site's value: a
Pipeline runner holding an arrow attempts at the rate of that arrow's
outcomes, and one nobody plays at its idle rate: an idle thief attempts
its bonds 9.3 times a second with no cursor on it, 1.1 with a cursor and
no key and 19,981 with right held, against 136,741 for every key at once,
so that 64 idle runners on the level cost nothing measurable (0.0052 real
seconds per physical second against 1.37; `spec/rate-budget.md`, section
8). When the key value of a mask changes between
slices the runtime reschedules the cell (`rekey`): an armed cell, or one
of a default class, draws a fresh exponential wait at the new rate, which
is exact because the rest of the old wait is exponential and independent
of everything else; a cell in its clock's delay keeps the delay, and its
first attempt reads the value when it arms. A reaction that takes a cursor
off its target (`remove(target)`) reschedules the target the same way, and
the source of an event is rescheduled after every event anyway.

`compile_option(keys(independent))` (or `--keys=independent`) keeps the
older meaning, every key an indicator of its own and any number active at
once, with every bound taken with each indicator at 1. No bundled model
needs it: a rate that can act only with two keys held at once (a chord)
draws a warning, and none of them has one. The bundled rates that read
more than one key are Pipeline's `dom_keys` and `off_keys` (B G1 + B G2:
d or g, o or g) and the forward step of both snakes (P (1 − GL)(1 − GR),
and in Pipeline (1 − GB) for breath as well: ahead unless a side arrow is
active); each is a sum or a product of "not latest" terms, exact per key
value, and acts with one key as it did. `tests/test_latest_keys.mjs` compares a
latest and an independent build of the same model on the same masks: steps
with a key held, the wait after a key pressed mid-run where no key means a
bound of 0 (exponential at the key's rate under default clocks, and like
the reference under declared clocks, the press falling within the delay or
after it), no step after a release, the wait after a cursor arrives at an
idle cell, the stack of held keys through the game layer, and Pipeline's
runner. `tests/test_indicators.mjs` checks the kernel
(idle wandering, a cursor without keys standing still, a held key stepping
at 10 a unit with its mask following, a tap giving one step) and the game
layer (holding, releasing and tapping arrow keys). Site reactions read them
too (`models/test/indicators_site.pl`): rows are tabulated per corner (each
indicator the site clauses read at 0 or 1), the kernel finds a site's corner
from its mask, and a spike coefficient gated by a key acts only where the key
is latest. Build such a rate with `=` (`R = 5 * G`), not `is`, as with
`basis/2`.

A clocked player steps as regularly as its clock. In
`models/test/clocked_keys.pl` the clock rings ten times a second
(`clock(me, 30, 0.1)`) and a held arrow at rate 50 makes a ring step with
probability 1 − (1 + 50 × 0.1 / 30)^(−30) = 0.99: 30 steps in 3 s with a
coefficient of variation of 0.17, the clock's own; idle at 0.5 a bond
(R = 2), 18% of the rings step; with two arrows held every ring steps
the latest one's way, and releasing it gives the rings back to the other
(`tests/test_clock_sat.mjs`, which also checks a walker moving only along
its heading, `models/test/clocked_heading.pl`, and that the worst event
stays within the certificate).

Reactions affect terminals through four side effects, recorded in the proof
like any other part of an outcome's identity. When the outcome fires on
sites (i, j): `gain(Meter, N)` adds N to the meter of the terminal whose
cursor is at i (the source; nothing if there is none), `all_gain(Meter, N)`
adds it to every terminal's, `swap` moves a cursor at i to j and one at j to
i, taking their masks along, and `remove(source)` or `remove(target)` takes
the cursor there off the board for good. There is no gain to the target, and
reactions never read meters, so meters are not hidden simulation state. The
kernel keeps a cursor map and each terminal's site in module memory and
counts the gains when such outcomes fire (6 instructions per gain, only for
those outcomes); the layer reads the cursors back and collects the gains
after each slice (`tests/test_cursor_effects.mjs`, on every kernel).
`gain/2` may be called anywhere in a reaction's proof, helper predicates
included, and proofs that reach the same new states with different gains are
different events: their rates add, and a firing commits to one of them, with
its gains (`( all_gain(m, 1) ; all_gain(m, 2) )` scores 1 or 2 at random).

A terminal joins as a character, `character(Name, State)`, and spawns:
spawning is `respawn(T, X, Y, State)` at the first of the character's
`spawn(Name, X, Y)` cells (in order of preference) holding no cursor, the
cursor placed and the character's state written as one act. A terminal
spawns when it joins and when the world restarts; `begin/0` runs before
any terminal exists. Spawn cells are found at compile time when the clauses are pure; a
clause that reads the game (`spawn(hero, X, Y) :- recall(start, X-Y).` or
`spawn(hero, X, Y) :- read(X, Y, floor).`) is run at each spawning, as a
world script, so a generated level can put its start anywhere. Cursors never share a cell, and a terminal that finds no free spawn
cell watches (`spectators(whole_board)`, the default). `agents(Name, N)`
allows N agent terminals of a character. Death is permanent: a removed
cursor plays no more, and lives belong in the cell's state (gems'
`player(Stones, Lives)`). With `remove_cursor_if_unresponsive`, a cursor on a
state none of whose rates reads a key is removed, unless
`may_be_unresponsive(State)` spares it (gems' stunned player, who gets up
again).

Game logic is ordinary Prolog in scripts. `begin :- Body` runs when the
world starts, each clause on the board the previous one left.
`happen(Shape, Owner, Rate) :- Body` runs when the owner's clock rings:
gamma waits of shape Shape (`inf` is regular, 1 exponential) and mean
1/Rate, for `world(Name)` one clock, for `terminal(Name)` one per terminal,
whose body runs with `self(T)` its terminal. A script may read the game with
`read(X, Y, State)` (the board; with X and Y unbound, every site that
matches), `self(T)`, `terminal(T)` (each terminal, in the order they
joined), `locate(T, X, Y)`, `removed(T)`, `cursor_at(X, Y, T)`,
`measure(T, Meter, Value)`, `count_type(Pattern, N)` and `recall(Key,
Value)` (the script's memory: its terminal's, or the world's), and act with
`write(X, Y, State)`, `place(T, X, Y)`, `respawn(T, X, Y, State)` (cursor
placed and state written as one act, which undoes a death),
`remove_cursor(T)`, `press(T, Key)` and `release(T, Key)` (the terminal's own
keys, as a tool driving its keyboard), `store(Key, Value)` (a ground value,
kept as a JSON term, so memories serialize), `restart` (a world script: `begin/0`
rebuilds the board and may read the world's memory, and every terminal
respawns as at the start, its stock meters reset, memories kept),
`gain(T, Meter, N)`, `all_gain(Meter, N)`,
`spray(State, X1, Y1, X2, Y2, Seconds)` (the painting tool for State moved
along the line over the time, at the tool's rate and radius, replayed from
the seed), `say(Text)` (a message to
acknowledge while the world runs on), `pause(Text)` (likewise, with the world
stopped) and `finish(Text)` (in a terminal timer, that terminal's session
ends; in a world timer, the world). A script acts only on its own terminal;
a world script may read any terminal. A curriculum is a state machine in
these terms: a terminal's scripts may respawn its character somewhere
easier, a world script may store the next level and restart once every
terminal is ready (`models/test/memory.pl`). The trainer's own knobs are
for learning only; difficulty belongs to the game. `meter(level,
memory(level))` shows a number from the world's memory. A predicate that
only scripts reach (a level generator), or that draws random numbers, is not
tabled, so each call draws afresh and no table outlives a run; scripts may
use the pure list predicates of `library(lists)` (`append/3`, `reverse/2`,
`msort/2`, `select/3`, `subtract/3`, `numlist/3` and the like). Gems' hunter has such a
curriculum: a hunter whose terminal has gone fifteen seconds without a catch
is moved near the explorer.

`route(X0, Y0, X1, Y1, Free, Dirs)` gives the directions of a shortest path
over cells matching Free (a pattern or a list of them), choosing among
shortest paths the one that keeps nearest the straight line from start to
goal, so it cuts across open ground as a line drawn on a grid would and
bends round what is in the way. `route(X0, Y0, X1, Y1, Free, Steps, Dirs)`
steps only in the directions listed in Steps, so a character whose arrows
move it orthogonally on a world with diagonals is routed orthogonally. Its
definition is Prolog
(`lib/rd_route.pl`); the game layer runs a JavaScript implementation, and
with checking on (as in `tests/test_game.mjs`) every call runs both and they
must agree. This is the pattern for library predicates that are slow in
Prolog: the Prolog is the specification, the native code is checked
against it. `models/lib/goto.pl` uses it for tap to go: a painting tool
stores the tapped cell in the terminal's memory, and a terminal timer holds
the arrow toward the next cell of the route (stepping only in the
directions of `key_dir/2`), replanning at every check, so
the character still moves only by its key rates (`models/test/route.pl`).
What a terminal may use follows the state under its cursor, as its view
does: `tool_for(State, Tool)` names the painting tools a terminal on State
may use (in `models/test/route.pl`, only a walker may tap to go; a terminal
without a cursor has none). Without `tool_for/2`, every tool is open to
every terminal.
The effects are performed as Prolog output is, in the order they are called,
so effects inside `forall/2` count; they apply if the body succeeds, all of
them or none (none if a stock meter would go below its minimum or a cursor
would land on another's cell). The scripts run while the game is played, on
the WebAssembly build of SWI-Prolog that also compiles models in the browser
(`lib/rd_play.pl`, through `viewer/compiler/rdc_core.js`): about 0.1 ms a
run, with the board, terminals and meters reached through functions the game
provides.

Scripts need not reach Prolog at all. The script compiler
(`lib/rd_pattern.pl`) turns a script, with every helper predicate it
reaches, into a program for the game's own interpreter
(`runtime/rd_vm.mjs`), a small backtracking interpreter of the same Prolog:
unification, if-then-else, negation, `forall/2`, `once/1`, `findall/3`,
`aggregate_all/3`, SWI-Prolog's integer and float arithmetic and standard
order of terms, the list predicates (SWI-Prolog's own definitions,
`lib/rd_vm_prelude.pl`), the atom predicates, and the game's reads and
effects. A helper is taken as its clauses, in clause order (while the game
plays, Prolog runs scripts in a module where nothing is tabled, so it gives
the same order). Cells are read as terms
through the cell type (`vm_type` in the game's JSON): the interpreter
decodes a code when it meets it and encodes a term when it writes one, and
`count_type/2` and `route/6` test each state they meet against the pattern,
so a game needs no table of its states. The per-state tables (`view/2`,
`sight/2`, `remember/1`, `tool_for/2`, `may_be_unresponsive/1`, `icon/3`,
`light/3,4`, `transmits/2`, `describe/2,3`, `drive/3`, and the states whose
rates read a key) are keyed by class, as
site reactions are (`lib/rd_keyed.pl`, `runtime/rd_keyed.mjs`): a state's
alternative and the fields the clauses read. `color/2` was already keyed
this way, per clause. A table of more than 65,536 classes reads each field
through classes of its values: each clause is run once with its fields
symbolic (the code lowering's interpreter), every place a field occurs lies
in a largest subexpression that reads no other field, and values that give
all of these the same values give the clause the same answers. So the pips
of a six-slot bag, a sum of one-slot lookups, class each slot by empty or
not: `models/test/bag.pl` (83,886,146 states) has an icon table of 68
classes, where reading the slots whole would be 16,777,220 (past the
budget). A component `[offset, width, radix, stride, map]` reads its digit
through `map`. A field of a nested union of several alternatives, whose
bits other states use for other fields, is still read whole. A character's
classes are made over its own alternatives. A character's keys and a policy's key prior are
worked out on one state of each class, so the game layer never
enumerates every state, and neither do the bond tables.
`models/test/wide_game.pl` has 65,539 states, its player counting coins
up to 255 and steps up to 63; `view/2` keys on nothing and `sight/2` on the coin
count (256 entries). Every script of the bundled games
compiles, level generators included, so these games play without Prolog,
and agent training runs them in rollout workers. A script that uses
anything else runs in Prolog, and a run the interpreter cannot finish the
way SWI-Prolog would (an integer beyond 2^53, an error) falls back to
Prolog. That includes a cyclic term (`X = f(X)`), which the interpreter
never walks: a walk over a term stops after four million nodes.
`tests/test_game.mjs` runs both on every script and checks the effects and
the random numbers drawn (1,001 runs, none falling back), and
`node tools/vm_diff.mjs MODEL.pl` does the same for any model.

No script can stop the game. Each run has a budget: 5 million steps of the
interpreter (inferences in Prolog) for `begin/0`, which builds levels (the
keys generator takes up to 2.1 million), and 500,000 for every other
script. A run that errors, exceeds its budget, or needs Prolog in a game
without it fails, with no effects. The game records it in `scriptErrors`
(the last 20, each with the tick, the script and the message), the viewer
shows the latest under the board, and play continues. A runaway `begin/0`
stops in about 2 seconds in the interpreter and 0.14 seconds in Prolog.
The tests require that no script of the bundled games fails; only check
mode throws, and only when the interpreter and Prolog disagree.
`random_between/3` and `random_member/2` in scripts draw from the game's
own seeded generator, in Prolog and the interpreter alike, so scripts
replay. Values in memory are JSON terms. Reactions cannot call scripts'
goals: a reaction that reads the game is rejected.

`models/games/gems.pl` uses the rest of the layer: a 40×40 cave generated by
a `begin/0` clause that writes every site from a hash of its coordinates,
seen through `view(player(_, _), 7)` (what a terminal sees follows the state
under its cursor) and drawn with icons from game-icons.net under CC BY 3.0,
fetched from a fixed commit of their repository. `icon(State, Icon,
Options)` draws every matching clause, so the player carries a small stone
while it has one:

```prolog
icon(player(_, _), 'delapouite/person', [color('#5fd3e8')]).
icon(player(S, _), 'lorc/stone-block', [color('#c9b99a'), scale(0.35), at(0.3, 0.3)]) :- S > 0.
icon(h(D), 'lorc/ghost', [color('#e07ae6'), face(D)]).
```

Hunters crawl along their heading (`dir(D)`, the heading as the direction),
stun the player they face and catch them the third time
(`h(D) + player(_, 1) => h(D) + remains @ 16.0 :- dir(D), remove(target).`);
stones dropped with WASD come from the player's state. A terminal timer ends
a caught player's session, and a world timer ends the world when the gems
are gone. 7,200 ticks with two terminals take 0.2 ms a tick.

For learned agents (`agent_training_plan.md`),
`drive(Policy, State, Features)` says which policy plays a state and what it
knows of itself, and `reward(Policy, Meter)` the meter whose gains reward
it; both compile into `model.json`. `runtime/rd_env.mjs` runs a game as a
training environment, headless: an agent is a terminal, joined as each
character a policy plays. It observes its cursor's view, each cell an r x r
patch of what the display draws with visible and remembered flags, and a
side vector of the meters terminal scripts read with `measure/3`, the count
meters and a waiting message; it acts by holding the keys rates read for a
decision interval (six ticks), and its reward is its reward meter's change
(`tests/test_env.mjs`, on gems, with `gem_seeker`). An agent starts out
doing what its state does when no one plays it: `agent.json` holds each
key's starting press probability, the idle rate of the outcomes the key
gates over the key's coefficient (gems' arrows 0.5/10 = 0.05, its drop keys
0.01/10, held to at least 0.001), and the key head's biases start at its
logit; validation samples presses as play does. While one policy trains,
the characters other policies play are on the board with no terminal,
acting by their idle rates. Gems has two roles: the explorer (`gem_seeker`,
rewarded for gems) and the hunter (`hunt`, rewarded for catches; arrows
crawl and turn it), and `node tools/train.mjs models/games/gems_train.pl
out/gems_train DECISIONS gpu POLICY` trains either under node. A trainer file includes
a game and declares, per policy, its network, `policy_value(Policy,
Layers)`, and how it learns, `learn(Policy, ppo(Options))`; compiling it
(`models/games/gems_train.pl`) also writes `agent.json` (`lib/rd_agent.pl`):
the input inferred from the game (the view, the keys, the observed meters
and their ranges, the features), every layer's shape and parameters (41,321
for gem_seeker), the memory to train, the options with defaults filled and
schedule predicates such as `rate_at(Step, R)` tabulated every thousand
steps, and an interface signature, a hash of what the network's shape
depends on, so that an agent loads only into worlds where it fits
(`tests/test_agent.mjs`). The CPU reference of learning is
`runtime/rd_nn_ref.mjs` (the network's forward and backward passes, the
clipped PPO loss over key presses, advantages, Adam, written one observation
at a time in doubles) and `runtime/rd_ppo.mjs` (rollouts from training
environments, then epochs of minibatch updates; validation with each key held
when its logit is positive). `lib/rd_learn_ref.pl` writes the forward pass,
the loss and the advantages again in Prolog. `tests/test_learn.mjs` checks the
gradients against finite differences and the JavaScript against the Prolog on
tiny networks, then trains `models/test/corridor.pl`, a corridor with the coin
at either end: the walker reaches the coin in close to the fewest moves after
about 3,000 decisions (two seconds), against 11 for a random presser.
`runtime/rd_gpu_nn.mjs` runs the same network on the GPU: WGSL generated
from `agent.json`, one kernel per layer and pass, the gradient summed over
the batch in partial sums (no atomics), then the clip and Adam. It takes any
GPUDevice, so the browser and node share it; under node the tests use Dawn's
bindings (`npm install` fetches the `webgpu` package, a test dependency only;
`tests/test_gpu_nn.mjs` skips without it or without a GPU). The test checks
the forward pass, the gradients and two Adam updates against the CPU
reference, for tiny networks, the corridor's and gem_seeker's, then runs the
whole training loop on the GPU in node and learns the corridor.
`rd_ppo.mjs` takes either learner (`CpuLearner`, `GpuLearner`) and acts on
all its games as one batch. `node tools/train_bench.mjs gpu|cpu` measures
training speed on gem_seeker.
`viewer/train.html` is the trainer page (linked from the viewer): pick a
trainer file (any bundled model with `policy_value/2`), and a worker
(`viewer/train-worker.js`) compiles it and trains its policy with
`runtime/rd_trainer.mjs`, on the GPU where the browser has WebGPU and on the
CPU reference otherwise. The page charts the return and episode length of
training and of validation (held-out seeds, keys held where the logit is
positive), and keeps checkpoints: the best validation is saved in the
browser's IndexedDB automatically, and checkpoints download and load as
files; one restores only into the same network (signature and layer list). A
held-out episode from each validation replays above the charts, over and
over, the newest first (`viewer/train_replay.mjs`): the worker sends its
seed, begin script and event log, and the page replays it on its own copy of
the simulation without Prolog, drawing the agent's view with its icons and
sight, so you can watch the agent improve without slowing the training.
The agent's tiles are drawn as the viewer draws them (`runtime/rd_appearance.mjs`:
color, hashed where `color/2` is silent, and each icon with its tint, scale,
offset and angle), by `runtime/rd_atlas.mjs` on an OffscreenCanvas in the
worker, from icon bitmaps the page decodes. `tests/test_trainer.mjs` tests the
trainer under node; `tests/test_train_page.mjs` drives the page in headless
Chrome (with the `puppeteer-core` test dependency; skipped without it or
without Chrome): the corridor learns in the browser on the GPU and resumes
from IndexedDB in a fresh page. The games can run in rollout workers
(`viewer/rollout-worker.js`, `runtime/rd_rollout.mjs`), which have no Prolog:
when every timer has a straight-line program, the trainer's worker runs
`begin/0` for each new game and sends the worker its effects as a begin
script (`Game.beginScript`), which rebuilds the same board; each worker acts
with its own CPU copy of the network and sends one rollout per update
(`tests/test_rollout.mjs`). Replay plays a game again from its seed (which
also seeds the timers' clocks and Prolog's random numbers) and its log of
joins, keys, acknowledgements and painting; Save replay writes that log as
JSON. `models/lib/rows.pl` draws a board from rows of characters with the
model's `legend(Char, State)`, in Prolog that any model can include.

Two games generate their levels in Prolog, in `begin/0`, from the game's
seed, and step up a level through the world's memory and `restart` when a
level is won (the levels are a curriculum for agents as well as people):

- `models/games/sokoban.pl` generates by reverse play: boxes start on their
  goals, and the keeper pulls them away along random reachable moves, so
  every level is solvable by construction. Boxes and pulls grow with the
  level. `tests/test_sokoban.mjs` solves every generated level with its own
  search, checks determinism, and plays level 1 with the arrow keys.
- `models/games/keys.pl` expands a context-free graph grammar into a mission
  graph with lock-and-key patterns (a key is always reachable without
  passing its door), lays it out by a force-directed simulation (springs on
  corridors, repulsion between rooms, square roots only), and etches rooms
  and corridors (the integer line-drawing algorithm) into solid rock,
  rejecting a layout in which any corridor touches a room or corridor it
  should not. A lattice layout is the alternative: each room on a free slot
  of a 7×7 grid beside its parent's, so corridors run straight and every
  layout that finds its slots passes (`default_layout(lattice)` in the
  model, or `store(layout, lattice)` in the world's memory before a
  restart). You carry one key at a time. `tests/test_keys.mjs` checks 180
  force-directed and 60 lattice dungeons: solvable under the one-key rule,
  etched as the graph says, and no door bypassable at any stage. Lattice
  dungeons generate in 6 ms on average, force-directed ones in 90.

`models/games/snake.pl` is snake built from local reactions alone. Each
body cell points to the next segment toward the head, so the snake is a
chain of pointers that no cell sees whole. The head steps into the cell
ahead, leaving a body cell that points at it, and a side arrow turns and
steps it in one reaction (the forward step's rate is `P * (1 - GL) * (1 -
GR)`, so while a side arrow is active the head can only turn). The tail
empties its cell and hands the tail on to the cell it points to. Head and
tail run on clocks of the same mean (8 beats a second, gamma shape 1000),
and each beat fires, so the length is held only by the two clocks keeping
time: over a minute it stays between 2 and 6 cells, from a start of 4.
With gamma shape 30 it ranged from 2 to 18 over two minutes, and with an
exponential tail clock up to 52. An apple swallowed marks the
cell behind the head as a bolus, which passes from cell to cell toward the
tail; the tail contracts into it and spends its next beat digesting
instead of contracting, so the snake grows by one. The snake starts as an
egg, which the first arrow hatches into a tail and a head, so the viewer
takes the egg's four arrows for its compass. `tests/test_snake.mjs` checks
after every tick that the pointers lead from the tail through every body
cell to the head, and checks turning, eating, growth by one (against
snakes that ate nothing, over twelve seeds), death at the wall and at the
body, and the length drift.

`models/games/dungeon.pl` runs at a fifth of its natural speed because its
rates go through `slow(R0, R) :- R is R0 / 5.`, which is ordinary Prolog
(a rate of 1 is once a second of real time). It is drawn with line of sight
(`sight/2`, `transparent/1`, `remember/1`) and icons that face their
heading (`icon(wolf(D), 'lorc/wolf-head', [color('#d9a3ff'), face(D),
turn(-90)])`, the art corrected by `turn/1`). Space fires a bolt the way
you face: `me(D, B, L) + floor => me(D, B1, L) + bolt(D) @ R :- dir(D), B > 0,
B1 is B - 1, key(space, G), R = 10 * G.`, the bolts carried in your state.

Light is a display property too. `light(State, Radius, Color)` makes a
state give light, and `ambient_light(Level)` (0 dark to 1 full; 0.3 when a
model declares lights but no level) sets how bright an unlit tile is. The
viewer lights each tile it draws by the ambient level plus each emitter's
color, falling off linearly to nothing a cell past the emitter's radius,
and multiplies the tile and its icons by it (dimmed or tinted below 1,
brightened above). Light travels in straight lines: it reaches a cell
along the line sight would follow from the emitter, and each cell between
them passes the share of it that `transmits(State, Fraction)` gives, 0
blocking and 1 clear (the first clause that holds; a state no clause
matches is clear). The emitter's cell and the lit cell do not count, so a
wall is lit on the side facing the light and casts a shadow behind it.
Without `transmits/2`, `transparent/1` passes light all or nothing, as it
does sight, and with neither every cell is clear. `light(State, Radius, Color,
flicker(Intensity, Seconds))` makes the light waver: its brightness is
scaled by 1 + Intensity n(t / Seconds), n a smooth noise in [-1, 1] made of
three sines at unrelated frequencies, each emitter with a phase of its own
from its cell, so neighboring torches do not flicker together.

A light's brightness can follow the game time: the fourth argument of
`light/4` may instead be a brightness, or a list of a brightness and a
flicker. A brightness is the name of one of the model's time bases
(`time_basis/3`), the value `basis(Name, B)` gives in the clause's body,
`sinusoidal(Period, Phase)` (the rates' `sinusoidal/3` with the time left
out), a number, or arithmetic over these in the language of time-dependent
rates (`min`, `max`, `cos` and the rest). The light's color is scaled by
its value at the game time, the simulated seconds the rates' time bases
follow, and the compiler rejects one that can go below 0. `ambient_light/1`
takes a brightness too, kept between 0 and 1:

```prolog
time_basis(daylight, T, min(1, max(0, 3 * sinusoidal(T, 20, 0) - 1))).
light(window, 4, '#ffffff', daylight).
light(grass, 1, '#ffffff', B) :- basis(daylight, B).
light(torch, 2, '#ff0000', [flicker(0.3, 0.2), sinusoidal(20, 0.5)]).   % burns by night
ambient_light(A) :- basis(daylight, D), A = 0.1 + 0.2 * D.
```

A light's value in the game's JSON gains a fourth item, the function's
expression (numbers, `"t"`, `["periodic", P, Knots]` and `[Op, Args...]`),
and the ambient level an `ambient_fn` beside its value at time 0; a model
that uses neither compiles to the same bytes as before.
`Game.lightMap(sites, t, tg)` gives the factors at real time t for the
flicker (steady without one) and game time tg (the simulation's clock by
default; `models/test/lights.pl`: a flickering white torch, a steady red
lamp and a wall, `tests/test_game.mjs`; `models/test/describe.pl`: a wall
stops a torch and a crate halves it, `tests/test_describe.mjs`;
`models/test/daylight.pl`: a window and grass lit by a clipped day
sinusoid, a torch that burns by night and flickers, and an ambient level
from 0.1 to 0.3, `tests/test_daylight.mjs`).

The rays cost little. Each light radius has a stencil of the cells it
reaches and the cells on the line to each, each code's light and share are
looked up once, and a cell whose alternative gives no light is passed over
on its low bits without a BigInt. What a light reaches and by how much
depends only on its site, its radius and the shares of the cells on its
rays, so each site's rays are kept between frames, with the codes of
those cells: a frame compares the codes (two 32-bit words a cell) and
looks up a share only where a code changed, and traces the rays again only
where a share did. On the whole-board search an emitter is passed over
when no wanted site lies in the rows (and, on a world without shear, the
columns) its light can reach, and the light is summed in an array over the
board. Daylight makes many sources: on a 64 by 64 board with a third of
the cells grass (radius 1), one in 40 a window (radius 4) and one in six a
wall, a frame takes 0.3 ms for a 32 by 32 view and 1.2 ms for the whole
board with the rays kept (0.5 and 1.1 ms with 5 cells changed a frame),
against 3.1 and 5.3 ms with the code before; a 32 by 32 view of a 256 by
256 board with such sources takes 1.3 ms, against 32 ms
(`tests/test_daylight.mjs` prints these; a fresh computation of every ray
checks the kept ones after random changes).

A state can be described in words. `describe(State, Text)` and
`describe(State, Viewer, Text)` give a line of text for a state, the
second as the character on Viewer sees it (the state under the cursor of
the terminal that asks), so two characters can read one cell differently.
The first clause in source order whose patterns match and whose body
succeeds gives the text, the body's first answer as Prolog without tables
gives it (helpers in clause order); a `describe/3` clause needs a viewer, and a state
no clause describes reads as its functor with underscores as spaces. Text
is an atom, a string, a number or a list of parts: atoms, strings,
numbers, nested lists, `and(Items)` (the items that are not empty, joined
"a, b and c"), `and(Lead, Items, Else)` (Lead and the items, or Else when
every item is empty) and holes. A hole is a variable of the state's
pattern written straight into the text. Its field stays open in the
table, and the runtime writes the field's value from the cell, as
`called(Value, Text)` names it or else with underscores as spaces. Every
other part is computed for each class of the fields the clauses read, so
the descriptions are a keyed table like the icons and never list the
states; an atom a body computes also reads as `called/2` names it.
`Game.describe(site, terminalId)` returns `{ text, term }`, term the whole
state written as Prolog. `Game.describeTerm(text, terminalId)` describes a
term given as Prolog text, such as a part of a character's state that the
viewer's status screen lists: a state is described as one, and anything
else reads as `called/2` names it, else as its functor or number with
underscores as spaces. From `models/test/describe.pl`:

```prolog
called(magic, 'magic user'). called(lock_pick, 'lock-pick set'). called(none, '').
describe(floor, "bare floor").
describe(potion(K), me(magic, _, _), ['a potion of ', K]).
describe(potion(_), 'an unidentified potion').
describe(me(C, H, O), [C, ' with ', H, ' hit points', Holding]) :- holding(O, Holding).
describe(bag(A, B, C), ['a bag', and(' holding ', [A, B, C], ', empty')]).
```

A magic user reads `potion(strength)` as "a potion of strength" and a
thief as "an unidentified potion"; the kind is a hole, so the two potions
are one class. The walker's class and hit points are holes and what it
holds is read, so its table has a class for each thing held:
`me(magic,4,none)` reads "magic user with 4 hit points". The viewers are
classed by the fields the `describe/3` clauses read of them (a walker's
class here). A state that some `describe/3` clause can match has a
template for each viewer class, and any other state has one.

`models/games/pipeline.pl` ports Pipeline, a BBC Micro game, to local
reactions, and adds a second character, a snake (`spec/pipeline-snake.md`).
The runner collects gems in rooms joined by pipes, on a clock of 6 steps a
second. Arrows step or turn it; g rotates its inventory (2 slots by
default, `inv_size/1`) with the cell in front, t throws the first object,
and u uses it. The objects are keys, potions and food (see the hit points
below), wrenches that turn a straight pipe,
pick-axes that break a wall, full buckets that put out a flame or a fire
and are then empty, empty buckets that fill at a puddle or a drain, and
matches that light a flammable fixture or start a flame on bare floor.
Wrenches, pick-axes and matches are used up when they work, and a thrown
object acts on whatever it lands in front of. Uses fail with `odds/2`: a
match 3 times in 10 (used up all the same), a pick-axe 2 in 10 and a
wrench 1 in 10 (both kept). The two outcomes are two reactions at the
key's rate times each chance. A kept object that fails leaves the runner
in a fumbling state for a moment, because an outcome that changes nothing
is not an event and would not cost the beat. Wooden walls, crates and
barrels burn: a flame or a fire next to one lights it, and it burns out to
floor after about two seconds (its own clock), lighting its flammable
neighbors and opening a way through. Drains are wall cells that put
puddles down on the floor beside them and soak them up again; a flame goes
out in a puddle. Barrels, crates and stone blocks weigh 1, 2 and 4, and an
impulse that meets another pushable object passes on to it with chance
p = min(1, 2 m1/(m1 + m2)) (1 - mu), mu = 0.1, as two reactions at rates
r p and r (1 - p): a crate moves a barrel 9 times in 10, a barrel moves a
stone block 9 times in 25.

A player in a pipe is `pp(Segment, Inventory, HP, Heading)` (a junction's
traversal state folded into the segment field) on a
faster clock. A straight segment passes the player on, lets it out onto
floor, or bounces it back. A junction tries left, then right, then ahead,
then back, a beat for each attempt, and turns only into a straight segment
aligned with the new heading, so a junction with no way out keeps its
player for good. Flames move forward and turn left when blocked. Traps are
local too: an eye in a wall sends a limited number of pulses along a wire,
a chain of wall cells that each point to the next, and a pulse that
reaches the gate cell shuts it with bars or opens it again.

The snake is a polymer: a chain of segments `sn(In, Out, L, W)` joined by
mutual bonds (`bond_dir/4`, drawn by `bond_style/2`; a fifth field, a
pulse, came later), each in port pointing
at the segment behind and each out port at the segment ahead, ending in a
head `hd(In, Mode, S, O)` (later with a wetness) whose in port points back at the last segment.
L is a stored unit (0 or 1), W a wet flag, S the head's stored length and
O the one object it carries. The snake moves only by the slithering-snake
move (no segment moves on its own): the head steps
into the cell ahead, which turns the cell it leaves into a segment (no
bond is carried, both ports are written in the step's two cells), and the
tail, the segment with a null in port, contracts a cell a beat by emptying
its cell and setting the next segment's in port to null. A step with S > 0
lays a segment holding a unit, and a tail holding one spends its beat
dropping it, so each unit grows the snake a cell. A moving head steps
forward on its own and turns with the side arrows; it picks an object up
by stepping onto it, scores gems, eats apples (4 units each) and opens
doors. Its body, spikes, a flame or a fire kill it; anything else stalls
it. A stalled head stays put while the tail contracts, and counts the beats
into S, one a beat up to 16 and then by doubling (an approximate counter)
up to 64, so S tracks the length absorbed with no signal from tail to
head. When the tail contracts into it the head is lone, `lh(Face, Mode, S,
O)`, a state with no port. A lone head steps on any arrow, laying the
tail, and regrows to S + 1 cells; with nothing stored it dies. It rides
pipes as a single cell, `ph(Segment, Traversal, S, O, Heading)`, and only
it throws and uses its object. A segment's W is dry, wet or burning. A dry
segment next to a flame, a fire or a burning segment catches at 6 a second
per burning neighbor and burns as a live segment, keeping its bonds: it
lights its dry neighbors and flammable fixtures, dries out against a wet
segment, goes out by itself at 0.5 a second, and flares into real fire,
`fixed(fire(snake))`, at 0.3 a second. The flare is a site reaction with
`release(home)`, so its partners' ports become null at once and the chain
splits (the head, which cannot hold a null in port, lets go on its next
beat and is lone). A step into a puddle lays a wet segment, which does not
burn. A head next to a fire or a burning segment dies, leaving a skull,
and keeps its bonds. The death throes follow (after the nematode game): a
segment whose out port points at a skull or a doomed cell, or is null (the
front of a headless piece), becomes doomed, `fixed(doom(0))`, at 60 a
second, so the doom ripples down to the tail; a doomed cell flickers red
and black through six phases of 0.04 s (`color/2` on a clock), bursts,
throws fragments onto the floor around it and becomes one, and fragments
wander and fade within a second or two. The snake joins as its own
character, `character(snake, lh(0, go, 3, none))`, spawned at the level's
`&`.

Everything that stays in place is a fixture, `fixed(K)`, and rules that
look at any neighbor list its kinds in small helpers, so the compiler
unfolds them into small tables instead of tabulating over all the state
codes; a rule that ignores its neighbor leaves it a free variable, one
case for every neighbor. A rule whose source state is a variable (a rule
written once for both riders, say) would make the game layer's per-state
tables key on whole states, so the pipe rules are written once for each
rider. The level is one hand-made 24×19 board with 7 gems. Gems are scored
on contact rather than carried, there is one key color, and there are no
lives. Before the snake and the new objects it compiled to 1,569 states in
about 20 s; with 7 object types, fire, water and the first snake (a one-way
chain of pointers) 11,440 states in about 175 s; with the snake as a
polymer 9,073 states in about 155 s, most of it spent merging the tables
of the runner's and the head's rules against the fixtures
(`lib/rd_units.pl`); with burning segments and the death throes 9,131
states and 637,208 table bytes in about 130 s. Pipeline runs on the Moore
world, so that projectiles can fly along all 8 directions, but everything
else keeps to the four orthogonal ones (`orth/1`, and `dir(D), orth(D)` in
rules that name no direction of their own); with the direction-set cases
and the pruning described in "Worlds and directions" that costs no cases
(1,496 before and after, 633,560 table bytes) and about 30 s of compile
time (164 s). Projectiles, `pj(Kind, Mode, A, T)`, are the one thing that
uses all 8 directions: a ray is a photon and a `bres` a line follower with
a two-step program (the 24 programs of `models/test/bresenham.pl`); both
fly at 12 cells a second, bounce off walls by the photon's stall and two
looks (a line follower blocked on an orthogonal step reflects at once),
put out a flame they fly into, wait beside players, and fall to the floor
at 0.5 a second, a mean flight of 2 s. They bring Pipeline to 9,259
states, 1,804 cases and 759,208 table bytes, compiled in about 234 s. A
bow and a quiver are objects: a runner holding both fires an arrow with f
(`key_repeat(fire, inf, inf)`, one arrow a press), a ray flying straight
the way it faces, and one arrow in ten uses up the quiver (two reactions
at the key's rate times 0.9 and 0.1). An arrow puts out a flame it flies
into. The snake cannot carry either, which keeps its states as they were:
11,157 states, 1,820 cases, 803,176 table bytes, about 255 s. Directed
castle walls, `fixed(dw(Kind, N))`, carry their outward normal N, any of
the 8 directions, in two kinds that differ in their look (an outer wall's
diagonal pieces are round buttresses, an inner wall's pointed corners). A
projectile or a moving snake head that meets one reflects in that one pair
reaction, with no stall and no looks: a heading X against the normal goes
to 2N + 4 - X (mod 8), the mirror at right angles to N, so head on it
reverses, and one along the normal reverses. A line follower's program is
mirrored whole, its turn negated. A snake head veers left or right on its
next step (two more head modes) or, sent back, stalls. With them Pipeline
has 12,389 states, 1,952 cases and 993,456 table bytes, compiled in
about 332 s.

The board is dim (`ambient_light(0.25)`) and some things glow (`light/3`,
`light/4`): a lamp fixture gives a steady warm light with a slight flicker,
fire and flames a bright red one that flickers hard, snake segments a pale
blue glow a cell around and a snake's head a bluish white one two cells
around (one cell when the snake is short), and walls and rock a very
faint green. The hand-made level has, off its scripted route, three
lamps, a drain, a puddle, a wooden wall over the gem pocket, a barrel, a
stone block, a bow, a quiver, a match, an empty bucket, castle walls along
the hall and a vent of flammable fumes. By day, light comes in through
windows in the start room's north and west walls and the vault's east
wall, and from the paving at the head of the hall and the grass by its
puddle, which are open to the sky.

Gases are the 16th top-level kind, `gas(K)` (the runner no longer waits
for a pushed crate to move and follows it, which made room: it stays put
and steps into the gap on its next beat). Each kind
declares `gaseous(K, Birth, Death, Diffuse, Mass)`: a particle walks onto
floor neighbors at Diffuse per bond, puts a copy onto a floor neighbor at
Birth per bond and vanishes at Death, which outweighs four births, so a
puff billows and dies away. Kinds in `passes_gas/1` swap with other gases
at Diffuse min(1, M1/M2). The kinds are steam (from a flame going out in a
puddle, or a fire boiling one), a dense and a light poison gas, flammable
fumes (from vents), venom (a snake's breath, poisonous and flammable) and
plasma: flammable gas next to anything burning catches at 40 a second per
bond and becomes plasma, which lives 1/20 s, lights what is next to it
(so a cloud goes up at once), and hurts or kills. Everything passes
through a gas or scatters it: the runner swaps places with it, a crate, a
thrown object, a projectile, a snake's head and a flame scatter it.

Runners have hit points and one buff or debuff,
`me(Inv, HP, Buff, Face)`: 8 hit points and none, strength, fire
resistance, berserker, invisibility, poisoned, sedated or burning.
Strength replaces the old push count: it wears off at a push with chance
0.1, 0.2 or 0.4 by the mass pushed, and with chance 0.01 a beat. Entering
a pipe takes the buff away (`pp/4` carries the hit points; its first
field folds a junction's traversal state into the segment, which keeps
the runner's codes to 22 bits). The runner
acts on its clock, so what happens over time happens on its beats: a step
carries the beat's chances (burning costs a hit point one beat in six,
poison one in twelve), and a runner standing still gets the same chances
at its pace through tick reactions. Spikes and walking into a fire kill
outright; a flame costs 3 hit points and sets the runner burning (fire
resistance: 1 and no burning; a berserker takes one less); plasma next to
the runner costs 2 at 6 a second per bond and kills outright at 1 a
second; poison gas and venom poison. Potions are used with u: strength,
fire resistance, berserker, health (every hit point), an antidote (cures
poison; left out again when rope came, see below) and an unknown potion (one of seven effects, each with chance
1/7, invisibility, poison and sedation among them); an apple restores a
hit point. Meat, a potion of invisibility and a secret poison were built
too (18 objects in 5-bit slots) and then left out, which takes the slots
to 4 bits: the browser's compiler could not write the larger tables. A berserker's pick-axe never fails, eyes do not see an invisible
runner (drawn faint), and a sedated runner's clock runs at half pace (taps
stay latched 0.4 s, `key_latch/2`, so its slow beat takes them). Hit
points are drawn as pips over the runner and the buff tints it:
`gain/2` credits only the source's terminal, and most damage comes from
the other cell's side, so no meter could track them. With the hit points
the runner has about 65,000 states on foot, and the objects it holds are
no longer drawn on it, since the compiler works out a character's keys
from one state per combination of the fields its icons read.

Snakes carry what they did (keys and tools); a head with a body deals
with an object ahead in place, on a beat, then steps on: it swallows
potions and food and destroys any other object it cannot carry. Every
potion wets the head, `hd(In, Mode, S, O, Wet)` (dry or wet; a lone head
is always dry); food, health and the protections (fire resistance,
berserker, invisibility, an antidote) add stored units. A wet head lays
wet segments and dries with chance 0.2 a step, and fire next to a wet
head dries it instead of killing it. Holding b breathes venom (a moving
head waits while it does). Now and then (once a second) the
segment ahead of the tail takes up a pulse (a field of `sn/5`), which each
segment passes on with chance 0.5; a head with nothing stored that
receives one gains a tail-proximity point (S = -1, -2, in the stored-length
field), losing one with chance 0.01 a step. A point restarts the head's
clock and costs it half a beat on average, so the segment that passed
the pulse takes a unit in return half the time and the tail pauses a beat
for it (so the length wanders by a few cells). A snake holding a point is
short: 0.98 of the beats at 4 or 5 cells, none at 8 or more. A short snake cannot
breathe venom, its head lights one cell, and it pushes and bites less: a
snake that is not short pushes any pushable object (0.8 a beat) and bites
a runner in front (2 hit points, 0.5 a beat). A pick-axe cuts a snake: the
cut segment is gone, the partner behind it does the death throes (its out
port points at floor) and the one ahead becomes a tail (an in port
pointing at floor is nulled), so the snake splits as a flare splits it.

Rope is a top-level kind of its own, `rope(Kind, In, Out, Tension)`, a polymer
on all 8 directions (the pair `r`), and a pushed object in motion became a
fixture, `fixed(imp(K, D))`, so the top-level kinds stay 16 (bond ports
must be fields of a top-level alternative, so rope could not be a
fixture). A coil of rope is an object (it takes the antidote's place). The runner gains a fifth field, its
tie: none, or the tension (loose or taut) of one more unit of rope held in
the runner itself. u with a coil in the first slot steps the runner back a
cell and leaves a unit whose in port points at what it faced: a crate or a
stone block holds it, anything else lets go. The last unit's out port
points at the runner, which has no port; a tied runner's step lays a unit
in the cell it leaves (in port null), which the previous last unit, still
pointing at that cell, links to at 300 a second. Only a loose runner
steps: the unit laid takes its loose tension and the runner becomes taut,
one unit of extension, so a taut runner cannot make taut rope. A taut
runner with a coil in its first slot pays it out at once (the coil is used
up and it is loose again: one more loose unit). Tensions swap along the
rope and with the runner at 30 a second. A taut unit takes up its
extension by hauling a taut runner back into its cell (12 a second), by
pulling the crate or block tied at its in port into its cell (12 divided
by the mass), or by fraying at a free end (6 a second); each removes one
unit and one unit of extension, so the loose units, the runner's own
counted, stay as many as they were. Loose units inside the rope wriggle
(carrying their bonds), taut ones move only to straighten, and units at an
end keep still (an end's partner, a runner or an object, does not point
back, and a carry would drop it). A taut unit bent through a right angle
around a wall, rock, castle wall or wooden wall at the inside of the bend
snaps; a tied runner that walks into a pulley (a heavy pushable object
that cannot be tied) changes places with it and threads the rope through
it, a sheave, which never snaps, hauls or wriggles. Fire next to a unit
burns it through at once (and the fire runs along the rope), a pick-axe in
hand and an arrow cut it, and a snake's head breaks through loose rope and
bunches (stalls) at taut rope or a sheave. Ports let go (become null) of
floor, a snake's segment, fixtures, untied runners and units that do not
point back; listing every kind of cell instead made some 500 cases.

The objects were revised (spec/pipeline-queue.md, "Objects, buffs and
combat (built)"). The full list is 25 objects in 5-bit slots; with them
Pipeline had 638,355 states, which the native compiler built in 199 s and
the browser's compiler could not (it ran out of its 1 GB stack), so 15 are
carried in 4-bit slots: the red key, potions of strength, fire
resistance, healing and an unknown potion, food, the pick-axe (which turns
pipes now; the wrench is gone), sword, shield, full and empty buckets, a
match, a bow, a quiver and a coil. The other ten (three more key colors,
stick, torch, flask of oil, fire quiver, bomb, two scrolls) keep their
rules behind `full_objects/0`. A runner has one buff at a time, so a
potion's side effect replaces its main effect (strength is berserker rage
half the time; fire resistance is speed or rage a third of the time each;
healing cures poison two times in three; the unknown potion is
invisibility or poison). Speed is a buff that halves the clock's delay;
a poisoned, burning or berserk runner cannot enter a pipe. Fights resolve
as P(hit) = 1/(1 + exp(-(A - D))) over helper sums of attack and defense
bonuses (weapon in the first slot, shield worn in the last, buffs; class
and level are not fields yet, so every runner counts as a thief of level
1): a runner cutting a snake, a lone head cutting with its mouth's weapon,
and a snake's bite. A weapon may break at a blow. A failed use spends the
beat with `reset_clock(home)` instead of a fumbling state. g facing a unit
inside a rope picks it up: the runner steps into its cell, the rope behind
holds the runner, the rope ahead lets go, and a loose unit becomes a coil.
With these, Pipeline has 247,261 states in 22 bits, 2,492 cases and
1,611,064 table bytes, compiled cold in 124 s natively and 129 s in the
browser's compiler under Node.

Snake segments are neck or body (`sn/6`). The head lays neck, which decays
to body from its tail end (0.25 a beat) and as tail-proximity pulses pass,
so a moving snake keeps a short, renewed neck, drawn brighter. Cutting a
neck segment leaves a doomed cell whose doom runs to the head as well as
the tail, and a head that runs into a neck dies. A head that runs into a
body segment splices, after the nematode game: in one pair reaction the
head moves into the segment's cell and takes its in port (joining the
body's tail side), and the cell it leaves becomes a neck segment pointing
diagonally at the body's head-side partner, which a second reaction
relinks. Segments may bond diagonally for this. Splicing into another
snake swaps the snakes' tails; crossing one's own body leaves a stable
loop. Where the partner lies straight ahead the join, and a push that
would keep the bonds, are both impossible, and the snake crashes.

Ground has a terrain: bare earth (`floor`) or `ground(T)`, paved, grass or
mud. Puddles carry the terrain under them (`puddle(T)`): on earth a puddle
soaks in and leaves mud, on grass it is mostly absorbed, on paving it
stays, and mud dries to grass or earth. The runner swaps places with the
ground it steps onto, so terrain it crosses shifts a cell back along its
path, and a step into grass or mud goes only 0.85 or 0.5 of the beats.
Making the runner carry its terrain took Pipeline to 445,519 states,
which the browser's compiler could not build; the snake, gases,
projectiles and flames keep to bare earth (spec/pipeline-queue.md,
"Terrain underfoot (built, with deviations)").

Days last 120 s and start at noon: two time bases, a sinusoid peaking
at noon (`sun`) and daylight, the sun clipped (`min(1, max(0, 3 * sun -
1))`, written out with `sinusoidal/3`), drive what changes with the time
of day. Daylight is full while the sun is above 2/3 and none while it is
below 1/3, with a smooth ramp between: 47 s of full day, 47 s of night,
and 13 s each of dawn and dusk. It drives the light that comes from what
is open to the sky: windows (`fixed(window)`, set in the outer walls,
solid and immovable, passing 0.8 of the light that crosses them) give
daylight five cells around, and paving, grass and puddles on them two cells
around, all with the brightness `daylight` (`light(fixed(window), 5,
'#a8a290', daylight)`). Bare earth (floor) and mud are not taken to be
open to the sky, since mud is what a puddle leaves on bare earth, by the
drain or anywhere indoors; grass that grows where such mud dries gives
daylight like any other. The light goes along rays like any other, so a
room is lit by day only through its windows and openings, and the
ambient level stays 0.25 by day and by night. Trees and bushes spread onto
fertile ground (not paving) faster by day than by night, following the
sun, mud grows bushes, and a blade cuts a tree into a stick and a bush
into a pushable herb. (Daylight used to come through sky cells, fixtures
in the rock that a square wave turned to day at dawn and to night at
dusk, because the ambient level and every light were constant; the sky,
its two site reactions and the square wave are gone.)

Wind is a gas with a heading, `gas(wind(D), _)`, puffed by fans and drifting
downwind; now and then it gives what is downwind an impulse: pushable
objects move, a loose rope unit goes taut, and an untied runner is shoved.
Runners are pushable: an impulse from wind, a moving object or a strong
runner turns a runner into a rider out of the pipes, `pp(shove, Inv, HP,
D)`, which goes a cell and lands on foot. With these, Pipeline has 257,091
states in 22 bits, 2,956 cases and 2,060,608 table bytes; the browser's
compiler builds it in 165 s at 1.39 GB resident, close to its limit (fire
arrows exist only when fire quivers are carried, which made the room).

With gases Pipeline has 12,798 states, 2,095 cases and 1,055,088 table
bytes (363 s); with hit points and buffs 272,174 states in 23 bits, 2,199
cases and 3,015,320 table bytes (578 s), then 249,070 in 22 bits (2,138
cases, 2,330,992 table bytes, 562 s) once the runner stopped following
pushed crates and the pipe rider's fields were folded; with the snake's
wetness 251,199 states, 2,176 cases, 2,720,144 table bytes (688 s); with
its senses 251,797 states, 2,245 cases, 2,866,720 table bytes (754 s);
and, so that the browser's compiler can write it, with three objects
fewer (4-bit slots, 20-bit codes) and objects ahead of a snake dealt with
in place, 181,198 states, 2,157 cases and 2,068,168 table bytes (802 s;
the times were taken with two or three compiles at once on a shared
machine; with the compiler round merged, 156 s). With rope, 312,762
states in 22 bits (the tie triples the runner on foot), 2,528 cases and
1,997,136 table bytes, compiled in 146 s. The antidote made way for the
coil, which keeps slots at 4 bits: with 16 objects in 5-bit slots (351,847
states) the browser's compiler built Pipeline but then ran out of memory
on a later model in the same instance of `tests/test_web_compiler.mjs
--all`
(spec/pipeline-snake.md, "Lights, gases, hit points
and snake senses (built)", which lists what the build changed from the
request; spec/pipeline-next.md, "Rope (built)" and "Compiler notes", the
compiler limits met on the way).
`tests/test_pipeline.mjs` checks each mechanism (the impulse and failure
odds over hundreds of trials, bunching against its counts, the snake's
bonds after every tick, the chain splitting where it burns; for rope, the
loose units conserved while a runner drags a crate, haul against pull
odds, snapping at corners and not through a pulley, threading, fraying,
burning, cutting and snakes) and plays the level through to the last gem.

Hands, classes and pushable crafting came next (spec/pipeline-queue.md,
"Hands, classes, pushable crafting (built, with deviations)"). A runner is
now `me(k(Class, Dominant, Off), HP, Pose, Level, Faction)`: a class
(fighter, ranger, thief, magic user), the two hands, 4 hit points, a pose
(the direction it faces, or D + 10 while it is shoved toward D), a level
from 1 to 4 and a faction, 0 or 1. Each object goes in one hand, and the
off hand also holds the runner's one buff or debuff, so catching a status
loses what that hand held (put down where a potion or a poison particle
was used up, destroyed otherwise). d and o swap a hand with the cell in
front, g rotates the cell in front through both, q drinks the potion in
front (a magic user reads a scroll into a flame), u uses the dominant
hand (or, with it empty, eats the food in the off hand or locks and
unlocks a door with the copper key). An object of another class is not
picked up; a ranger takes a bow as a quiver. Potions, herbs, scrolls,
coins, jewels and the brass and iron keys are light pushables any runner
pushes, and a pushable carrying an impulse crafts with what it meets:
potions mix, treasure credits its guild, a key toggles its door's lock. A
guild, `guild(Class, Credit)`, levels up a runner of its class that walks
in with credit enough. Doors are copper, brass or iron, locked or
unlocked; a runner walking through an unlocked one swaps with it and is
pushed on, and the door swings back into its frame once that is free.
Runners are pushed by an impulse held in their pose. Held rope (`held/3`:
at an end or in the middle, loose or taut) lets a runner stand in a
rope, slide along it and drop it by stepping away. Runners fight runners
by the logistic of attack less defense, sums of one-field lookups on the
kit and the level that the compiler keys on (derived keys), with the
victim's facing, and rage, 0.8 from its own faction and 0.2 from the
other; uncontrolled runners attack the other faction now and then, and
anyone when berserk. As requested the runner had about 3.5 million
states; four hit points, the impulse in the pose, one hand per object,
every status in the off hand and fewer objects carried bring Pipeline to
330,880 states in 22 bits, 3,375 cases and 3,758,344 table bytes; the
native compiler builds it cold in 167 s (964 MB resident), the browser's
compiler in about 177 s (1.74 GB resident under Node).

With the code lowering (`compile_option(lower(auto)).` in the model) most
of those cuts are undone (spec/pipeline-queue.md, "Restored with the code
lowering"). A runner is `me(k(Class, Dominant, Off, Buff), HP, Facing,
Level, Faction, Impulse)`: the buffs (strength, fire resistance,
invisibility, speed, burning) have a field of their own, and only the
debuffs, berserker rage and poison, live in the off hand, where catching
one clears the buff and displaces the hand's object; 8 hit points with
the original damage; a facing beside an impulse field, so a shoved runner
keeps its facing; a blow that lands turns its victim to face the attacker
with chance 0.8, independently of the rage roll. The bomb, the ranger's
poisoned quiver (darts that poison), the potions of healing and
unidentified potions and the brass and iron keys are carried again. A
pushable bag, `bag(S1, ..., S6, M)`, is a queue of six slots: facing it,
d, o and g take the first object into the hand it goes in or put the
held object into the first empty slot; fire burns it with its contents,
a bomb's blast destroys it. Pipeline has 573,878,258 states in 38 bits
(the bag's 84 million times the rest), 4,200 cases and 4,158,800 table
bytes; the native compiler builds it in about 820 s (1.66 GB resident
with a 2 GB stack limit; the default 1 GB also fits), the browser's
compiler in about 735 s (1.53 GB). The
fights between runners are units of code, which takes the certified
worst case to 70,524 instructions an attempt; measured attempts stay near
1,500. `palette/1` leaves characters, snakes, riders and flames out of
the painting tools, and `tool_for/2` gives a playing terminal none of
them (a runner gets tap to go, below).

Every kind of Pipeline cell has a short description (`describe/2`,
`describe/3`): what an object is for, which way a pipe segment runs (and
that crosswise it blocks a runner and bounces a rider back, and that a
pick-axe turns it), that a crate needs strength, a door's kind and lock, a
guild's class and credit, a bag's contents, and a runner's class, level,
hit points, what it holds and its buff, as an ally or a rival of the
runner asking. A magic user knows each potion lying on the floor, where
the others know healing and the rest only by color; a thief knows a
lock-pick set; another class's weapon says whose it is. The runner's
class, level, hit points, hands and buff are holes, so the table has 2,156
classes and 164 templates and compiles in 0.6 s. Walls, rock and what is
set in them block light, while bars, doors, crates, barrels, stone blocks,
trees and the guilds dim it (`transmits/2`); the rest is clear. The
level's light map, all 576 cells with its walls, rock, lamps, windows and
open ground lit, takes 0.15 ms a frame with each site's rays kept (1.0 ms
when every ray is traced again, 0.39 ms with the code before the rays were
kept; it was 0.34 ms with the sky window). Each class
has a figure of its own, from the icon sets the model already uses: a
fighter's helm, a ranger with a bow, a thief with a sack and a magic
user's hat, colored by level. With the class drawn, the runner's icons
read 5,120 combinations of fields, where they read 1,280; the icon table
in `model.json` grows from 1.5 to 4.0 MB (the whole file from 6.1 to
10.1 MB; the descriptions take 30 kB and the light shares 17 kB), and a native compile from 831 to
958 s of CPU.

A runner taps to go (`models/lib/goto.pl`): `tool_for/2` gives a runner
on foot the goto tool and nothing from the palette, and its route
(`walkable/1`) crosses only empty space and what diffuses aside: floor,
ground of every terrain, puddles and the thin gases (steam, fumes and
wind; not plasma, poison or venom). It never goes through a pipe and never
pushes anything, so a crate, a bag or a potion in the way is gone round,
and a cell reachable only through a pipe gets no route. The runner's
arrows move it orthogonally, so on the Moore world the route steps
orthogonally (`route/7`).

A player reported that the first room cannot be left: the pipe in its
floor is horizontal, so it will not take a runner from above. The top
segment lies across the way on purpose (from the chamber below, a rider
bounces off it), and the room's way out is the crate in its east wall,
which a strong runner pushes east into the hall; one push opens the gap.
The scripted route in `tests/test_pipeline.mjs` plays this and passes on
the current rules, so the room can be left, but nothing told a player
how. Now a runner in the first room is told once, two seconds in (a
terminal timer that calls `say/1` and remembers that it has), to push the
crate east once a potion has made it strong, and that the pipe lets it in
from above only after a pick-axe turns it. The descriptions of the pipe,
the crate and the potions say the same.

With `view/2` the camera follows the cursor, easing toward it as it moves
(see "Camera" under Animation). The camera is not part of the game:
nothing in a model reads or moves it. On
hex worlds the viewer draws hexagonal tiles, and sight and icon facing
follow the hex geometry. The viewer's terminal joins as the character chosen
on the status screen (each card shows its starting state's icon, or its
color), or watches. While it plays, the character's keys are buttons on
the board, held as long as they are pressed, for touch screens. A
character's keys are those read by the rates of reactions whose source is a
state of its kind (the functor of its starting state), and the compiler
gives each a direction: the one in which it moves the character (an `r/6`
clause for that direction reads it and swaps the cursor to the neighbor),
or else the one direction any reaction reads it in
(gems' w, a, s and d drop a stone to one side). Four keys whose directions
are up, left, right and down and which the same clauses read form a
compass: the arrows that walk, the four drop keys. A key with no direction
may act relative to where the character faces (its icon's `face(Dir)`, or
else the way its one state-dependent moving key takes it): forward or
backward (it swaps the cursor toward the facing direction or away), left,
right or reverse (it turns the state a quarter counterclockwise, clockwise, or
about). Left and right keys form a keypad, with forward above, backward
below and reverse between when the character has them
(`models/test/tank.pl`).

The status screen is a modal page over the board, opened by the status
button on the board's right edge, by Escape, or by Tab on the board, and
closed by Resume or the same keys. It opens by itself when a game starts
(and on "Play again" or Reset), titled "Choose a character". It shows two
live maps side by side (the cells around the character, drawn as the board
is, and the whole level a pixel a cell, the character ringed), the
characters (a card restarts the game as that character, and closes the
screen), and what the character carries: its state, described as the panel
below describes a cell, then each of its arguments, a compound argument
(Pipeline's kit `k(Class, Dominant, Off, Buff)`, a bag) taken apart into
its own, each with its description and term. A held object is described by
the game's `describeTerm(Term, Terminal)` when the game layer has one, else
by its name with underscores as spaces; without names for the fields, a
number such as hit points or level shows as itself. The game waits while
the screen is open, as the Pause button makes it wait (no ticks run, and
the clock skips the time on resuming, so nothing happens to the character
meanwhile); at the start, the one tick that places the character runs
first, so that the screen can show it. The play screen itself has no
cards.

While the viewer's terminal plays, the board takes the screen's width and
height, and a view
is drawn at the screen's pixel density, 16 cells across the shorter side
(at most the `view/2` window's width; a catalogue entry's `"view": Cells`
or `?view=Cells` in the address sets another number) and as many cells
along the longer as fit. Joining selects the Move map tool, so a tap on the
board paints nothing and a drag pans the view; choosing a brush paints
again. The + and − buttons on the board's right edge, the wheel, and with
the Move map tool a two-finger pinch zoom the view, between 5 cells across
and the board's width (up to 64). A key that drives the character brings
the view back to it, panned and zoomed as when play began, over 300 ms. A
tap in the gaps of a compass or of the other keys' box presses nothing.

When the character may use the goto paint tool (`models/lib/goto.pl`;
`tool_for/2` decides who may), a Go to button (a map pin) shows above the
zoom buttons. Pressed, it arms the tool: the next tap on the board (a drag
still pans) sets the target, through the game's events, and the
terminal's timer walks the character there along `route/6`. The target is
ringed, with a dashed line from the character to it (the route keeps
nearest that line; the route itself is the script's and is not drawn).
A key that drives the character cancels the walk: the page uses the goto
tool on the character's own cell, whose route is empty, so the script
lets go of the arrows and clears the target. Since a script's `release/2`
lets go of keys the player may be holding, the page presses again, through
the game's key events, any game key it still holds down.

A panel at the top of the board describes the cell the character faces (its
icon's `face/1`, else the way it last stepped, else its own cell), or, with
the Move map tool, the cell under the pointer or the last touch, until a key
drives the character again: a short text, and below it the full state as a
Prolog term, which a tap on the panel hides or shows. The text comes from
the game's `describe(Site, Terminal)` when the game layer has one (`{text,
term}`, the text depending on the state and on who is looking); otherwise
it is the state's name with underscores as spaces. An unseen cell (`sight/2`)
is described as unseen.

The compiler finds these by running each reaction clause that can read a
key on the character's states, one state per class of the fields the
reactions and icons read (or, past 4,096 classes, the fields their
patterns test). A pair clause is run by the classes it distinguishes
itself rather than once per state with the partner unbound, which made
the body enumerate every partner it could build (for an attack on a
runner whose defense sums lookups on several fields, every combination of
them). For each way its patterns match (the source an alternative of the
character's kind, the partner any), the source's fields split into raw
keys (those the body or the rate reads, or that occur twice) and the
rest, which only outputs use; a body that sums one-field lookups is
rewritten as for derived keys, each sum one variable K and the lookups
gone from the body. The character's states are grouped by their raw keys'
values and their share of each sum, and the body runs once per group: the
raw keys bound, each partner field the body reads bound to each of its
values (a whole state of more than 4,096 values is left to the body),
each K set to the group's share plus each reachable sum of the partner's
other summed fields, the rest of the partner unbound. A state's new state
is the outcome's, its output-only fields filled in from the state. A
clause with no sums leaves the partner unbound, as before; every bundled
model's keys are the same. Guards on a partner's field now see it bound:
an attack whose rate needs `H2 > 1` was left out before (the comparison
failed with `H2` unbound) and is found now. A group whose run fails runs
its states one at a time as before. Site reactions run on each state.

The pad that moves the character sits in the
bottom left corner; other pads and every other key (a round button with
its name) sit in the bottom right. The viewer never looks at a key's name
except to label its button. `runtime/rd_game.mjs` runs the tick loop
(joins and keys, the simulation to the tick's end with the timers ringing on
the way, cursors, latches and gains read back after each slice, meters) at
60 ticks a second and has no DOM code.

The viewer and the sandbox give the ticks at most 70% of the display's
frame interval, 12 ms at 60 Hz (`Game.tickWithin`). On a module that stops exactly at a time (clocked and
switching modules), a tick that runs out of time is left part done, its
simulation stopped at a time inside the slice, and goes on in the next
frame; keys, paint and joins that arrive meanwhile wait for the next tick,
as they do between ticks, and the pieces end exactly where they say, so
the game is the one whole ticks give (`tests/test_snake.mjs` plays a game
cut into ticks with deadlines already passed and gets the same board). On
other modules a tick runs whole, and the budget limits how many run in a
frame. A board that needs more real time than it simulates therefore slows the game
down and leaves the page responsive. The HUD then shows the game's speed
relative to real time over the last second (`speed 0.17x`) while it is
below 0.95.

### Sandbox

`viewer/sandbox.html` (on the site,
<https://ianholmes.org/games/cavern/prolog-first-compiler/viewer/sandbox.html>)
puts you straight into a world of your own. It is the viewer in a mode with
no catalog (`viewer/sandbox.mjs` drives `viewer.mjs` through its `sandbox`
export): the page composes a model from rule modules in `models/sandbox/`,
compiles it in the compiler worker with the usual progress display, and runs
it as a game whose one character is your player, steered by the arrow keys
or the on-screen compass. The modules' painting states make up the brush
palette.

The world fills the screen, fitted without margins, with everything else
on top of it: meters as numbers at the top, a tool strip (down the left
side, or across the top on a narrow screen) whose first tool, Move, is
chosen at the start and leaves the board alone when touched, so a stray
touch paints nothing; the brushes after it; Pause and a menu button in the
top right corner; the key pads at the bottom; and the compiler's status,
which fades a few seconds after its last news. The menu button slides a
settings page over from the right, a scrolling list of collapsible
sections: the world (new world, size), the picker of worlds, games and
demos, the rule modules, the brush's settings and the saved worlds.

A camera looks at the board. Its zoom runs from the whole map to the view
around your player (`view/2`, else 7 cells each way), the scale moving
geometrically between them; far out the board is drawn one pixel a cell,
close in as tiles with icons and bonds, crossfading between 8 and 14 pixels
a cell. By default it snaps: in to your player when it joins, slowly out to
the map when it dies. The wheel and a two-finger pinch zoom by hand until
the next of those, and the map and grid buttons (the grid square or hex,
as the world is) jump all the way out and in. Midway, faint miniviews of
the two ends show in the right corners. The brushes fade as the view
closes in, and the key pads show at half strength far out. With the move
tool, a drag pans and a tap sends your player there: the page presses the
compass keys for it (through the game's key events, so replays keep them),
toward the larger component of the displacement, until it arrives, stops
moving for 1.5 s, or you press a key yourself.

The bundled games and demos of `viewer/models/index.json` load from the
picker under "Worlds, games and demos", or from a link (`#game=snake`):
their prebuilt modules and, for a game, its scripts, with no compile. They
run on their own rules; Recompile returns to the module world. Saved
worlds head the same picker and remember which game they were, so a saved
snake world loads as snake. The polymer and membrane modules draw their
bonds (`bond_style/2`).
`tests/test_sandbox_page.mjs` drives the page in headless Chrome.

| Module | What it adds |
|---|---|
| `core` | `world(moore)`, `empty`, `wall`, the player (always included) |
| `polymers` | monomers `poly(Kind, In, Out)` that drift carrying their bonds, bond and unbond (`assemble.pl`) |
| `diamond` | a seed that builds a closed loop of four monomers (`diamond.pl`); needs polymers |
| `tendril` | a tip that grows a polymer by a Markov chain over phases (`spurt.pl`); needs polymers |
| `birthdeath` | internal insertion and deletion on the polymers (`indel.pl`); needs polymers |
| `photons` | `ph(Kind, D)`: travel, stall, scan, bounce off anything not empty (`photons.pl`) |
| `bresenham` | line followers `bl(Kind, A, T)`: straight lines and slopes of 1:2 and 2:1, bouncing off anything not empty by reflecting their step program (`bresenham.pl`) |
| `hunters` | crawl along a heading, turn, catch the player they face (after `gems.pl`) |
| `boxes` | crates the player pushes, by impulse and wait (after `pusher.pl`) |
| `liquid` | evaporation and condensation by `tally/2` (`liquid.pl`) |
| `membrane` | closed rings with orthogonal ports that hold particles inside (`membrane.pl`) |

The default set is core, polymers, diamond, tendril, photons, hunters and
boxes. Modules compose by convention. Each names its states under its own
functor and its helpers with its own prefix (`poly_`, `ph_`, `box_`, ...),
so nothing collides; the only shared states are core's. A module declares
itself in header comments (`% sandbox:`, `% title:`, `% needs:`, `% bonds:`,
palette labels), which `viewer/sandbox_modules.mjs` reads to order the
includes and tick dependencies. Hooks with clauses in several files let
modules extend one another: `poly_kind/1` (each builder adds the kinds of
monomer it lays, which then drift and bond like any other) and
`core_thing/1` (each module lists the skeletons of its states, so photons
and boxes can match "anything but empty" by skeleton without reading every
state's fields, which kept the photons' tables from growing to 560,000
rows). Each module's `begin/0` clause scatters a few of its things on empty
cells of a new world. The liquid's evaporation is a site reaction
(`tally/2`), which runs beside the bond modules. The snake is not a
module yet; since bonds now run with declared clocks, it could become one.

Keeping the number of distinct state skeletons at 16 or fewer matters: past
that the dispatch tests only A's tag and table merging took 60 s for every
module together. Natively every module together now compiles in 33 s
(19.5 s before the line followers). In headless Chrome the default set
compiles in 7.2 s; every module took 11.4 s before the line followers and
has not been timed since. Compiled builds are cached in
IndexedDB under a hash of every source the compiler reads, so a returning
visitor's world is back in under 0.1 s. Save and Load keep named worlds in
localStorage: module set, size, the grid's codes as base64, and the term each
code stands for, so a world still loads when a newer compiler encodes the
states differently. Loading compiles (or fetches) the world's own module set
first. The world you leave is saved too and restored on your next visit.
Recompiling with more modules keeps the world on the board; New world
rebuilds it. The URL hash names the module set (`#modules=polymers+photons`),
so a link opens the same rules.

The line followers are the costliest module to compile. Each of their
bounce reactions makes a case for every skeleton in `core_thing/1`, and
their turn field is a key the photons' cases do not have: natively, every
module together compiles in 33 s with them against 19.5 s without (the
same machine, back to back). The first version took 43 s: its reactions
called five or six helpers each, and the compiler weighs unfolding every
helper call, so each reaction now calls two or three. Their state is a
product of independent fields (kind, step and turn) rather than a joint
field of the 24 programs, which merges into fewer units: 109 against 172
for every module, and with core alone 9 against 43, at 1,379 instructions
per attempt in the worst case against 1,916.

`tests/test_sandbox.mjs` compiles each module with core and its needs, the
default set and every module together, then plays each world for 20 to 30
seconds, checking after every half second that every bond is mutual and that
photons, line followers, boxes, hunters, walls and liquid keep their
numbers, and that the player pushes a box.

## Pure Prolog simulator

`rdsim.pl` simulates constant-rate models with no compilation step, using the
reference rule evaluator and exact uniformization:

```
swipl rdsim.pl -- models/rps.pl --size=32 --time=2 --seed=1
```

It is a proof of concept, 30 to 50 times slower than the compiled module
(22,000 to 51,000 events per second). Mean densities on `decay`, `rps`,
`two_speed` and `runtumble` agree with the compiled simulator (largest |z| of 14
comparisons: 1.28). It rejects clocks, time-dependent rates, sheared worlds
and models with more than 256 states.

## Verification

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

## Surface CRNs: importing simulator manifests

`tools/scrn_import.pl` reads a manifest of the surface CRN simulator
(Clamons, Qian and Winfree 2020; the web version at
dna.caltech.edu/Surface_CRN_Simulator, the package at
github.com/sclamons/surface_crns) and writes an rdc model and its initial
state:

    swipl tools/scrn_import.pl -- MANIFEST OUT    # OUT.pl and OUT.grid.json
    swipl rdc.pl -- OUT.pl OUTDIR

and `setGridByNames(sim, grid.grid)` (runtime) loads the initial state. It
reads the whole manifest format: transition rules with the rate in `(..)`
or `{..}` anywhere in the line (fractions and Python-style numbers such as
`.03` included), the initial state (whitespace- or comma-separated), the
colormap (with classes), `!INCLUDE`, comments, and the settings `geometry`
(square or hex) and `wrap`. Totalistic rules are not supported.

The simulator fires a unimolecular rule (r) A -> B at rate r per site, and a
bimolecular rule (r) A + B -> C + D at rate r per unordered adjacent pair
holding A and B (each orientation at rate r when A = B). rdc rates are per
oriented bond, so a bimolecular rule is written once, on bonds from A to B
(`A + B => C + D @ r`), and a unimolecular rule as r/k on each of a site's k
bonds (`A + X => B + X @ R :- num_dirs(K), R is r / K`). The importer writes
its reactions in this arrow syntax. The square grid
is the `vn` world. The hex grid (offset rows) is the axial `hex` world:
offset cell (x, y) is axial (x - floor(y/2) mod W, y), and with wrap the
sheared torus is the simulator's. Without wrap the grid is padded on the
right and at the bottom with an inert state `edge` that no rule reads, which
on the torus separates opposite sides exactly.

`make scrn` imports `models/scrn/*.txt` and runs `tests/test_scrn.mjs`:
every rate syntax and the per-bond rates; one A next to one B reacting by
t = 1 in 0.6305 of 4,000 runs (exact 1 - 1/e = 0.6321, sd 0.0076); and hex
adjacency with and without wrap, where every true neighbor of a marker is
reached and no other site is.

Writing the hex test found a bug in the kernel: the uniformized kernel for
non-directional models computed neighbors on an unsheared torus, so hex
worlds without direction weights wrapped vertically without the half-height shift
(still a hex torus, but not the rectangle the world declares). It now uses
the same neighbor code as the directional and clocked kernels.

## Compile-time scaling

`python3 tools/bench_compile.py run [--limit S] [--jobs N] [--quick]` compiles
random flat models (S atom species, R random constant-rate rules, with and
without merging), the bundled models and any imported surface CRN examples
(`make scrn-examples`), recording compile time, the certified worst case
and table size in `bench/compile.json`; `plot` draws `spec/fig-compile.pdf`
(Fig. 1 of the spec). On a Xeon W-3223 (four compiles at a time, 600 s
limit):

![Compile time and certified worst case against species](spec/fig-compile.png)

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

With the cache (see "How it compiles"), a rebuild after an edit to one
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
whose units keep their bits and the game's keys survive it (see "How it
compiles"). A rebuild of Pipeline from the cache after adding a fixture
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
  (above, "Games"), and a character's classes are made over its own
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
  and joint outputs (above, "The code lowering").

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

## Limitations and next steps

* **Full tabulation.** A larger merge cap does not make the compiler
  tabulate state pairs: merging stops at one table per dispatch group keyed on
  the field classes the rules read (copy fields never enter a key), and merges
  are evaluated by enumerating the merged table, capped at 65,536 raw entries.
  Building merged tables from their parts would lift that cap.
* **Fewer instructions per attempt.** About 183 of every attempt's
  instructions are fixed bond choice, RNG and update, and the per-unit
  prefixes (tests, key, skip) dominate the rest. Merging is greedy, with a
  flat size cap; a cost model that weighs table memory against measured
  frequencies (from the profiling build) could choose merges better.
* **Comparisons between fields.** Guards such as `S1 > S2` defeat per-field
  classes; interval-labelled decision diagrams would store them in linear
  rather than quadratic space. Derived keys cover a comparison of two
  sums of lookups when the fields are read nowhere else; a guard between
  fields that are also written (the cavern's diffusion) is not one.
* **Derived keys** are found only for sums: a lookup that reads two fields
  (`shield_count(Slot1, Slot2, N)`), a product of lookups or a `min` over
  them leaves the clause on raw keys, and so does a lookup that fails for
  some value of its field. A unit keyed on a sum is not merged with other
  units.
* **Wide cells.** Every per-cell table reads word 0, so the fields they read
  must fit there together with the ports; neighborhood rules and spike-basis
  site reactions take states of one word (32 bits for the spike basis).
  The layout search tries two layouts and builds the module under each,
  which makes a wide model's compile 2.7 times as long (75 s against 28 s
  for `wide_state.pl`); a mixed-radix packing that
  shares a word between fields whose ranges are not powers of two, an
  order that puts the most-read fields in word 0, and interleaving a
  cell's words in one cache line instead of planes are not tried.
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
  keep painting smooth at high speeds. Colors are per state, with no
  projection views (geology only, signals only) yet.
* **Ecology.** The cavern rates are illustrative. With the current ones the
  population fills the open cave; nothing here is calibrated.
* `models/cavern_tiny.pl` and `cavern_large.pl` embed `models/cavern_rules.inc`
  and `models/cavern_display.inc` textually, since models cannot load files.
