# The rdc language

The full reference. For an introduction with worked examples, start with the
[README](../README.md). [spec/rdc-spec.pdf](../spec/rdc-spec.pdf) is the formal
definition: the language, the worlds, the statistical law every implementation
must sample, and the cost model.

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
  (optional) control the viewer's painting tools. See [Painting tools](viewer.md#painting-tools).
* Any other predicates are helpers. They may be recursive (every user predicate
  is tabled, so left recursion over finite domains terminates) and may use
  stratified negation `\+ G` on ground goals.
* Allowed builtins: control (`,` `;` `->` `\+`), unification and term
  comparison, `is` and arithmetic comparison, `between/3`, `succ/2`, `plus/3`,
  `member/2`, `memberchk/2`, `nth0/3`, `nth1/3`, `sum_list/2`, `max_list/2`,
  `min_list/2`, type tests, `functor/3`, `arg/3`, `=../2`. Anything else (assert,
  I/O, cut) is rejected.

## Writing reactions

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

## Reserved names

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

## Stochastic semantics

For an ordered pair `(A,B)`:

    Q[(A,B) -> (C,D)] = sum over reaction clauses k of rate_k(A,B,C,D)

Within one clause the answers `{(C,D,Rate)}` of the body form a set: several
proofs of the same outcome are one event channel, not several. Separate clauses
add. A clause that gives one `(C,D)` two different rates is rejected. Identity
outcomes are null events. Every oriented bond is a proposal site, so a rule that
ignores `B` (for example `A + B => empty + B @ 0.02`) fires at 0.02 per bond, and a
site of degree k loses its occupant at 0.02k.

## Site reactions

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
bits an outcome's program bits are stored apart from its code (see [Wide
cells and the cell layout](compiler.md)), and a spike basis is limited to 32 bits. A site rate may follow the time through declared basis functions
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

## Neighborhood rules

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

## Particles with a heading, and liquids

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

## Bonds and polymers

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
structure of `cell/1` (see [How it compiles](compiler.md)). A fix-up lists the partner sites it writes, and the event-driven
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

## Modules

A model may be split across files with `include('file.pl').` facts (paths
relative to the including file); the clauses are spliced in where the fact
appears, and cycles are rejected. `models/world/world.pl` is built this way.

## Worlds and directions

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
([Kernels](compiler.md#kernels)), and every kernel passes it in those bits, so the dispatch
and the bound M work unchanged; copies into outcomes have the state's width, so the
direction never reaches a written state. A model without `r/6` compiles to
the same bytes as before. (`dir/3` and `faces/2`, which weighted an
initiator's choice of direction, are gone; a model that still declares one is
rejected with a pointer to `r/6`.) All model predicates are tabled, and tabled
answers do not come back in clause order, so the compiler and the reference
evaluate `clock/2,3` and `color/2` clauses in order explicitly.

## Per-cell clocks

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

## Time-dependent rates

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
5.3 M to 5.7 M events/s (before the change of tree described under "Per-cell clocks").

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

### Daily rates: `models/lib/daily.pl`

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

### Basis mode: rates that mix time profiles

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
