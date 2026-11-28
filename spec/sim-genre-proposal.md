# Management games in the fast subset: an amusement park and a town builder

How an amusement-park management game and a town builder could be made
from painted states and local reactions, using the fast subset of rdc:
pair reactions (with `dir/1` and bond carries), site reactions with
`tally/2`, `release/1` and home-port carries, per-state clocks, bonds, and
the game layer's palette, `paint/3` tools, meters, `gain/2` and timers.
The aim is the genre, not any particular game: no names, characters, art
or specific mechanics are taken from existing titles.

Both genres fit. Two scratch models were written and compiled to test the
mechanisms below (paths in the last section):

- `park.pl`, an amusement park: 1,347 states, compiled in 12 s, 174 KB of
  tables, run headless through the game layer. Visitors arrive, follow a
  diffusing scent to queue tails, ride, pay and leave; money and
  reputation rise; the paint tools charge for building and refuse when
  funds are short; the handyman mends a broken ride.
- `town.pl`, a town builder: 702 states, compiled in 20 s, 3.1 MB of tables
  (mostly site-reaction rows). Zones grow under power, beside job-scented
  roads; commuters pay tax on arrival; power reaches a 32 by 20 town from
  one plant as waves in an excitable medium, and the town goes dark within
  180 s of the plant being bulldozed.

The rest of this note gives the mapping for each genre, what does not fit
and the least extra logic each gap needs, the state and table costs met
along the way, the starter model, and a ranked list of compiler and
runtime features.

## Mechanisms common to both genres

| Genre mechanic | In the subset | Tested |
|---|---|---|
| Building (zones, paths, rides) | palette states, or `paint/3` tools that debit a stock meter and write the state | park |
| A scalar field (scent, pollution, land value) | a level field in each cell's state: a source sets its neighbor to the maximum, a cell two below a neighbor rises to one below it, every level decays slowly | park, town |
| A long-range on/off signal (power, water) | waves in an excitable medium (ready, fire, rest) that reset a hold timer in each cell they reach | town |
| Agents (visitors, commuters) | occupants that move by pair reactions, faster toward a higher field level | park, town |
| Queues | a chain of tiles, each pointing at the next, that links itself from the ride outward | park |
| Money | `all_gain/2` in pair reactions (fares, admission, tax), debits in `paint/3`, upkeep in a world timer | park, town |
| Demand | a world timer reads a meter and rewrites a control cell (the park's gate) | park |
| Growth and decline | site reactions on the cell's own fields and `tally/2` of its neighbors | town |
| Breakdowns, repairs | a clocked state that sometimes moves to a broken state; the player's key-driven pair reaction mends it | park |

Four idioms came out of the scratch models, each found by a compile that
failed or ran slowly:

1. **List neighbor kinds positively.** The park's queue tile first unlinked
   with `q(D, O) + Y => q(none, O) + Y :- dir(D), \+ queue_target(Y)`. The
   negation keys the rule on the neighbor's whole state: 111,683 entries in
   each of four directions, 22 MB of tables, 4.6 GB of compiler memory and
   38 s. Listing the kinds the tile unlinks from (`not_queue_target(grass).
   not_queue_target(path(_, _, _, _)).` and so on, one clause each) cut that
   to 174 KB and 12 s. This is the fixture idiom of `pipeline.pl`.
2. **Accessor helpers must not enumerate carried fields.** A field that
   lives in several kinds of state (pollution on land and on zones) is best
   read and written through a helper, `polluted(S, P, S2, P2)`, so one rule
   covers every pair of kinds. Written with `member/2` and `between/3` on
   the fields it only carries, the helper exceeded the compile budget of 50
   million inferences; with those fields left unbound it compiles in seconds
   and the fields pass through as copies.
3. **Encode zero and nonzero structurally when a tally must test it.** A
   tally pattern matches states by unification, so it cannot ask for a
   level above zero. Writing the job scent as `none` or `on(L)` lets
   `tally(road(on(_), _, _), N)` count the job-scented roads next to a home.
4. **Gradient comparisons are cheap if nothing else is keyed with them.** A
   visitor's step compares its cell's level with its target's
   (`F2 > F1`). Comparisons between fields defeat per-field classes, so the
   table is keyed on both levels, but with nothing else in the key it has
   486 entries at 9 levels.

## The amusement park

### Core loop

The player lays out paths, queues and rides with tools that cost money,
and walks the park as its handyman. Visitors pay admission at the gate,
follow a "fun" scent to the tails of queues, wait, ride and pay a fare.
After a ride a visitor wants another or heads home following an "exit"
scent. A visitor who wanders too long loses patience and leaves unhappy.
Glad departures raise reputation and sad ones lower it; reputation sets the
gate's arrival rate. Litter wears patience down faster; rides break down and stall
their queue until the handyman walks into them.

### Mapping

- **Ground and building.** `grass`, `path(F, X, Occupant, Litter)`,
  `q(Dir, Occupant)`, `ride(Kind, Riders, Phase)`, `gate(Level)`. Tools are
  `paint/3` clauses that check the cell, debit the painter's money with
  `gain(T, money, -C)` and write the state; a stock meter with minimum 0
  makes the whole tool run void when the park cannot pay.
- **Scents.** Each path cell carries two levels, fun F and exit X. A free
  queue tail scents only the path cell behind it, so a full queue stops
  attracting visitors once its scent decays, and the gate scents its path
  neighbors with X. Ranges are `fun_max/1` and `exit_max/1` hops.
- **Visitors.** The occupant field: `v(want, Patience)`, `v(home, glad)`,
  `v(home, sad)`, or the handyman `me`. A wanting visitor steps into a free
  path cell at rate 4 uphill in F, 0.6 level and 0.15 downhill; a leaving
  one does the same in X. Visitors squeeze past each other and past the
  handyman at a low rate, so a one-wide path does not deadlock.
- **Queues.** An unlinked queue tile points at a ride next to it, or at a
  linked tile that does not point back, and unlinks when its target goes.
  A visitor enters a queue tile only by walking the way it points, so the
  only entrance is the tail; side tiles that border a path cannot be cut
  into. Visitors advance up the chain and board from the head.
- **Rides.** Boarding increments the rider count and pays the fare with
  `all_gain(money, P)`. A full ride starts at once, a part-full one after a
  while. The running phase has a clock, `clock(ride(K, _, run), 20, M)`,
  which holds the ride for its duration with a coefficient of variation of
  0.22; when it is armed the ride lets its riders out, or in one cycle out
  of fifty breaks down. Riders step out onto free path; two in three want
  another ride.
- **Money and reputation.** Admission and fares are pair-reaction gains;
  upkeep is a world timer, `count_type(ride(_, _, _), N)` then
  `all_gain(money, -N)`. A second timer reads the reputation meter and
  rewrites `gate(G)`, whose level sets the arrival rate.

### What does not fit, and the least extra logic

| Gap | Within the subset | Extra logic |
|---|---|---|
| Building costs and refusing when broke | `paint/3` with a stock meter | none beyond the game layer |
| Adjustable ticket prices | a price field in the ride's state, set by a "price tag" tool that rewrites it; boarding rate falls with price | none; each price level multiplies ride states |
| Arrival rate from reputation | the gate's level, rewritten by a world timer | a timer every 2 s (done) |
| Long walks from gate to ride | scent range is the level count; signposts (a painted tile that re-emits at full strength toward the way it points) chain ranges | none; see "Long-range routing" below |
| Visitor memory (rides taken, cash in pocket) | a field per fact on the occupant | none, but each fact multiplies every path state |
| Riders keep their identity through a ride | a ride holds a count, so riders come out with a fresh draw of what they want | per-rider fields in the ride's state if it matters |
| Multi-cell rides | a one-cell ride with an icon; or a footprint stamped by `paint/3` with the pieces deferring to one hub cell | a stamp tool (each site a script call, about 0.1 ms) |
| Inspecting a ride or visitor | the viewer decodes the state under the cursor | an info panel, graphs over time |

### Cost of the scent range

Path states are (levels of F) x (levels of X) x 8 occupants x 2 litter
states, so the range costs its square in states. Table bytes barely move,
because the rules that compare levels key on nothing else:

| Range (hops) | States | Bits | Table bytes | Compile |
|---|---|---|---|---|
| 4 | 451 | 15 | 147,168 | 4.9 s |
| 6 | 835 | 15 | 136,840 | 6.2 s |
| 8 | 1,347 | 17 | 173,912 | 12 s |
| 12 | 2,755 | 17 | 187,512 | 14 s |
| 16 | 4,675 | 19 | 333,656 | 41 s |

The certificate is 4,169 to 4,190 instructions per attempt (clocked
kernel). The park uses no site reactions, so the 16-bit limit on site
tables does not apply.

## The town builder

### Core loop

The player paints residential, commercial and industrial zones, roads,
power plants and parks. A zone that is powered and beside a road grows in
density; homes need a road carrying a job scent and grow faster beside
parks and slower in pollution. Homes send commuters onto the roads; a
commuter climbs the job scent and pays tax on reaching a lit workplace,
and one arrival in five makes the workplace grow. Industry pollutes its
surroundings. Anything unpowered or cut off from roads declines.

### Mapping

- **Zones.** `zone(Kind, Density, Power, Pollution)`; `road(Jobs, Car,
  Power)`; `land(Pollution)`; `plant`; `park`.
- **Power as waves.** A hop-limited field (as for the park's scents) with 5
  levels reached only the block next to the plant in the test town. Waves
  have no range limit at a fixed cost: `pw(Phase, Timer)` with phases
  ready, fire and rest. A plant now and then fires the conductor next to
  it; a firing cell fires its ready neighbors (rate 40 per bond), rests
  (0.25 per bond) and becomes ready again (0.03 per bond). Each wave sets
  the hold timer, which runs down between waves (0.015 per bond per level,
  3 levels). A cell is lit while its timer is above zero. The rest phase
  is long against the firing phase, so a wave does not run backward.
- **Pollution and land value.** Hop-limited fields on every kind of ground,
  through accessor helpers (idiom 2). Land value need not be a field of its
  own: growth rates read pollution in the cell and count parks with
  `tally(park, K)`.
- **Jobs and commuting.** Workplaces scent the roads next to them; the
  scent relaxes along roads. A commuter (a car occupant on a road cell)
  climbs it as visitors do, and pays `all_gain(taxes, 1)` on arrival.
  Workplaces grow from arrivals, a local form of demand: shops and
  factories reached by many commuters grow, and in the test town the
  commercial column next to the homes grew densest.
- **Growth and decline.** Site reactions on the zone's own fields and
  tallies of `road(on(_), _, _)`, `road(_, _, _)` and `park` (three
  patterns, the current limit). An empty lot that is lit and beside a road
  is built on now and then, which breaks the start-up deadlock (homes need
  jobs, jobs need commuters, commuters need homes).

### What does not fit, and the least extra logic

| Gap | Within the subset | Extra logic |
|---|---|---|
| Town-wide demand for each zone kind | commuter arrivals drive workplace growth; job scent drives home growth | a global knob that rates read (feature 1), so a timer can set demand from `count_type/2` ratios |
| Tax rate | per-arrival tax from pair reactions; a timer can bill per building | a global knob for the rate's effect on growth |
| Taxes per building per second | not possible: site reactions take no `gain/2` | a world timer with `count_type/2` (cheap at 1 Hz), or feature 3 |
| Long commutes | job-scent range is the level count | wave-pointer routing (below), or a native distance field written by a script |
| Water | another wave medium, a second phase and timer per conductor | none; each utility multiplies conductor states by about 12 |
| Congestion slowing growth | cars occupy road cells, so jams form; counting cars next to a zone is a fourth tally pattern | feature 4 |
| Larger buildings | each cell grows on its own | bonded clusters, or a stamp tool |
| Budgets, graphs, advisors | meters show totals; `count(Pattern)` meters count kinds | UI panels |

Site reactions and clocks cannot share a model yet (`rdc.pl` rejects the
combination), so the town has no clocks and its waves use exponential
waiting times, which is why the rates above span two orders of magnitude.
A wave fails to cross a hop with probability 1/41 (rest at 1 a second
against relay at 40), and a shorter firing phase would raise that. The
rest phase must then be longer still, so that no wave runs backward, and
the hold timer must outlast several waves. Gamma clocks on the fire and
rest phases would make the waves regular and fast.

### Long-range routing within the subset

Hop-limited gradients cover as many hops as they have levels. Three ways
past that, in order of cost:

1. **Signposts**: a tile the player paints with a direction, which re-emits
   the scent at full strength on the side it faces when it receives any.
   Ranges chain; the player builds the routing, which is in the spirit of
   the genre. A ring of signposts pointing at one another sustains itself
   after its source goes, so they should decay unless refreshed from ahead.
2. **Wave pointers**: each destination kind sends waves as power does, and
   each road cell records the direction its last wave came from. Waves
   travel at a near-constant speed, so the first arrival comes along a
   near-shortest path and the pointers form a tree toward the nearest
   destination. Agents follow pointers. Cost per destination kind: phase
   (3) x pointer (5) per road state. Not built here; the town's power waves
   test the propagation half of it.
3. **A native distance field**: a library predicate that, like `route/6`,
   is specified in Prolog and run natively, computing hop distances over a
   pattern and writing a declared field, called by a timer. This is outside
   the simulation and rewrites many cells at once.

## State and table costs

- **Pair tables** key only on the fields the rules read (copies stay out),
  so a scent field costs states but few table bytes, as in the park's table
  above. Rules that leave a neighbor unconstrained under negation key on its
  whole state (idiom 1).
- **Site tables** today hold a row for each state code and each combination
  of tally counts, times the most outcomes in a row, at 16 bytes an
  outcome: about |S| x (k + 1)^p x Omax x 16 bytes for p patterns on a world
  of degree k. The town: 702 states x 125 count combinations x about 2
  outcomes x 16 bytes, about 2.8 MB of its 3.1 MB. On the Moore world the
  same model would need 729 combinations, about 16 MB, over the current 8
  MB budget, so the von Neumann world is the cheaper choice for tally-heavy
  towns. The site tables are being widened to 32-bit states keyed only on
  the fields the rules read, which removes the 16-bit limit and would let
  a zone's carried fields (pollution, power phase) stay out of the key.
- **Every field multiplies every state of its kind.** A town zone of kind x
  density x power (12 values with waves) x pollution has 432 states; one
  more 4-level field (crime, say) makes 1,728. Keep the per-agent state
  small, keep utilities as waves rather than levels, and compute derived
  quantities (land value) in rates instead of storing them.
- **Speed.** The park at 96 by 96 (48 copies of the test layout, 276
  visitors) runs 0.62 ms of compute per 1/60 s tick; at 192 by 192 (807
  visitors), 2.9 ms. The town at 32 by 20 runs 900 s of game time in 0.23
  s; at 128 by 120, 300 s in 2.0 s (6.8 ms per tick). The town's runtime
  chose the direct kernel, whose certificate is 40,295 instructions per
  event against 804 per uniformized attempt.

## Starter model: the amusement park

The scratch model `park.pl` (224 lines) is the smaller of the two genres:
no site reactions, so it keeps clocks, and one field pair. Its states and
core rules, abridged:

```prolog
world(vn).                                  % directions 0 east, 1 south, 2 west, 3 north
fun_max(8). exit_max(8). patience_max(3).
capacity(wheel, 4). capacity(coaster, 3).
price(wheel, 3). price(coaster, 6).
ride_time(wheel, 6.0). ride_time(coaster, 4.0).

cell(grass).
cell(gate(G)) :- between(0, 3, G).
cell(path(F, X, O, L)) :- fun_max(FM), between(0, FM, F), exit_max(XM), between(0, XM, X),
    occupant(O), litter(L).
cell(q(D, O)) :- qdir(D), member(O, [none, v]).
cell(ride(K, N, Ph)) :- capacity(K, C), between(0, C, N), phase(Ph).
occupant(none). occupant(me).
occupant(v(want, P)) :- patience_max(M), between(0, M, P).
occupant(v(home, H)) :- member(H, [glad, sad]).
litter(clean). litter(dirty).
qdir(none). qdir(D) :- direction(D).
phase(load). phase(run). phase(out). phase(broken).

% scents: relax toward a higher neighbor, decay slowly
path(F1, X, O, L) + path(F2, X2, O2, L2) => path(F, X, O, L) + path(F2, X2, O2, L2) @ 20 :-
    F2 >= F1 + 2, F is F2 - 1.
path(F, X, O, L) + Y => path(F1, X, O, L) + Y @ 0.1 :- F > 0, F1 is F - 1.
q(D, none) + path(F, X, O, L) => q(D, none) + path(FM, X, O, L) @ 20 :-
    dir(B), direction(D), is_opposite(B, D), fun_max(FM), F < FM.
gate(G) + path(F, X, O, L) => gate(G) + path(F, XM, O, L) @ 20 :- exit_max(XM), X < XM.
% (and the same two rules for X)

% visitors arrive, pay, climb scents, lose patience, leave
gate(G) + path(F, X, none, L) => gate(G) + path(F, X, v(want, P), L) @ R :-
    G > 0, R is 0.15 * G, patience_max(P), all_gain(money, 5).
path(F, X, v(home, H), L) + gate(G) => path(F, X, none, L) + gate(G) @ 10 :-
    ( H == glad -> all_gain(rep, 1) ; all_gain(rep, -1) ).
climb(S1, S2, R) :- ( S2 > S1 -> R = 4.0 ; S2 =:= S1 -> R = 0.6 ; R = 0.15 ).
path(F1, X1, v(want, P), L1) + path(F2, X2, none, L2) =>
    path(F1, X1, none, L1) + path(F2, X2, v(want, P), L2) @ R :- climb(F1, F2, R).
path(F1, X1, v(home, H), L1) + path(F2, X2, none, L2) =>
    path(F1, X1, none, L1) + path(F2, X2, v(home, H), L2) @ R :- climb(X1, X2, R).
path(F, X, v(want, P), L) + Y => path(F, X, O, L) + Y @ R :-
    ( L == clean -> R = 0.02 ; R = 0.08 ),
    ( P > 0 -> P1 is P - 1, O = v(want, P1) ; O = v(home, sad) ).
path(F, X, v(K, P), clean) + Y => path(F, X, v(K, P), dirty) + Y @ 0.01.

% queues link themselves from the ride outward; entry only from behind
q(none, O) + ride(K, N, Ph) => q(D, O) + ride(K, N, Ph) @ 5 :- dir(D).
q(none, O) + q(E, O2) => q(D, O) + q(E, O2) @ 5 :- dir(D), direction(E), \+ is_opposite(E, D).
q(D, O) + Y => q(none, O) + Y @ 5 :- dir(D), direction(D), not_queue_target(Y).
not_queue_target(grass). not_queue_target(gate(_)). not_queue_target(path(_, _, _, _)).
not_queue_target(q(none, _)).
path(F, X, v(want, _), L) + q(D, none) => path(F, X, none, L) + q(D, v) @ 4 :- dir(D), direction(D).
q(D, v) + q(E, none) => q(D, none) + q(E, v) @ 8 :- dir(D), direction(E).

% rides: board and pay, start, run on a clock, unload or break
q(D, v) + ride(K, N, load) => q(D, none) + ride(K, N1, load) @ 8 :-
    dir(D), capacity(K, C), N < C, N1 is N + 1, price(K, P), all_gain(money, P).
ride(K, N, load) + Y => ride(K, N, run) + Y @ R :-
    capacity(K, C), N >= 1, ( N =:= C -> R = 20 ; R = 0.03 ).
ride(K, N, run) + Y => ride(K, N, Ph) + Y @ R :- ( Ph = out, R = 20 ; Ph = broken, R = 0.4 ).
ride(K, N, out) + path(F, X, none, L) => ride(K, N1, out) + path(F, X, V, L) @ R :-
    N > 0, N1 is N - 1, patience_max(PM), ( V = v(want, PM), R = 6 ; V = v(home, glad), R = 3 ).
ride(K, 0, out) + Y => ride(K, 0, load) + Y @ 20.
clock(ride(K, _, run), 20, M) :- ride_time(K, M).

% the handyman sweeps as it walks and mends what it walks into
path(F1, X1, me, L1) + path(F2, X2, none, L2) => path(F1, X1, none, L1) + path(F2, X2, me, clean) @ R :-
    dir(D), key_dir(K, D), swap, key(K, G), R = 10 * G, ( L2 == dirty -> gain(swept, 1) ; true ).
path(F, X, me, L) + ride(K, N, broken) => path(F, X, me, L) + ride(K, N, out) @ R :-
    dir(D), key_dir(Ky, D), key(Ky, G), R = 10 * G, gain(mended, 1).

% game layer: tools that charge, upkeep, demand
meter(money, stock(150, 0, 99999)). meter(rep, stock(10, 0, 99)).
meter(guests, count(path(_, _, v(_, _), _))).
paint(path, X, Y) :- read(X, Y, grass), self(T), gain(T, money, -1), write(X, Y, path(0, 0, none, clean)).
paint(coaster, X, Y) :- read(X, Y, grass), self(T), gain(T, money, -90), write(X, Y, ride(coaster, 0, load)).
happen(inf, upkeep, 0.2) :- count_type(ride(_, _, _), N), N > 0, C is -N, all_gain(money, C).
happen(inf, demand, 0.5) :- once(( terminal(T), measure(T, rep, V) )),
    G is min(3, max(1, V // 8 + 1)),
    forall(read(X, Y, gate(G0)), ( G0 == G -> true ; write(X, Y, gate(G)) )).
```

The full file adds the squeeze-past rules, the queue and wheel tools,
colors, icons, a 24 by 16 test layout (three rides with two-tile queues on
a loop of path, the gate below) and the handyman character.

### Results

Compile: 1,347 states in 17 bits, 65 cases in 25 units, 173,912 table
bytes, M = 58.58, certificate 4,190 instructions per attempt (clocked
kernel), 12 s and 125 MB natively.

A 180 s headless game (60 ticks a second, no keys pressed): the path and
coaster tools charged 91 (money 150 to 59) and a second coaster was
refused at 59; money then rose to 524 from admissions and fares less
upkeep, reputation from 10 to 21, the demand timer moved the gate to level
3, and one wheel broke down and stalled its queue. The fun field reads as a
noisy distance field, falling about one level per hop away from the free
queue tails. No script failed. In a separate check, holding the right arrow with a
broken wheel next to the handyman mended it within half a second (`ride(wheel,
1, out)`, `mended` 1).

## The town test

`town.pl` (112 lines) has the mapping above. Compile: 702 states in 13
bits, 28 cases in 17 units, 3,128,600 table bytes, certificate 804
instructions per uniformized attempt, 20 s. In a 32 by 20 town (roads every
fourth cell, homes on the left, shops in the middle, industry on the right,
one plant, one park), after 180 s 307 of the 314 zones were lit; by 900 s
there were 22 dense homes (density 3) and 9 dense shops (concentrated in
the column nearest the homes), and 14 to 30 cars on the roads at each minute. With the plant
bulldozed at 600 s, lit zones fell to 196, 81, 25, 4, 1 and 0 at 30 s
intervals, and every building had declined to density 0 by 180 s. The same
model with power as a 5-level hop field (`town_gradient.pl`) lit only the
7 zones nearest the plant.

## Features that would help most, ranked

1. **Global knobs in rates.** A value set by a world timer and read in
   rates as indicators are (`knob(demand_r, G)`, thinned against its bound
   with the knob at its maximum). It turns meters into town-wide effects:
   zone demand from `count_type/2` ratios, a tax rate that slows growth, a
   ticket price that slows arrivals. Today the only route from a meter to
   the board is rewriting cells, which works for one gate cell and not for
   every zone in a town.
2. **Site reactions together with clocks.** `rdc.pl` rejects a model with
   both. The town wants gamma-timed fire and rest phases (regular waves at
   rates closer together, so faster power and routing) and construction
   delays; the park would use tallies for crowding and litter around rides
   while keeping its ride clocks.
3. **Gains from site reactions.** `gain/2` and `all_gain/2` in a site
   reaction (`site_reaction_with_effects` today) would let each building pay
   tax or upkeep at its own rate, in proportion to its density, without a
   timer that scans the board.
4. **Compiler warnings for whole-state keys.** A warning when a unit keys on
   a neighbor's entire state (the park's 111,683-entry queue rule), naming
   the clause and suggesting a helper that lists kinds, and a warning when a
   helper enumerates fields it only carries. Both cost minutes to find by
   hand and gigabytes when missed.
5. **A fourth tally pattern, or tallies over a field test.** Congestion,
   crime and crowding each want a count of their own beside road and park
   counts. A pattern with a guard (`tally(road(_, car, _), N)` is already
   expressible; `tally(zone(_, D, _, _), N) :- D >= 2` is not) would also
   remove the need for idiom 3.
6. **Stroke direction and footprints in paint tools.** A tool that receives
   the drag direction could lay oriented tiles (one-way roads, queues,
   signposts) in one stroke, and a footprint declaration could stamp a
   multi-cell building without a script call per site.
7. **A native distance-field predicate for scripts.** Specified in Prolog
   and run natively like `route/6`, writing hop distances to a declared
   field on a timer: global routing for both genres when local gradients
   and waves are not enough.

## Files

Scratch directory (session-specific; it may be cleared):
`/private/tmp/claude-501/-Users-yam-ianholmes-org-games-cavern-prolog-first-compiler/d2d86dd3-db3a-47eb-bf38-25396e9ed4ce/scratchpad/park/`

- `park.pl`: the amusement park (compile with `swipl rdc.pl -- park.pl out`).
- `town.pl`: the town builder with power as waves; `town_gradient.pl`, the
  earlier version with power as a hop field.
- `run_park.mjs MODEL OUTDIR SECONDS|mend`: plays the park through the game
  layer and prints meters, the board and a census; `mend` runs the repair
  check.
- `run_scale.mjs OUTDIR SIDE SECONDS`: the park layout tiled over a large
  board, timed.
- `run_town.mjs OUTDIR SECONDS [cut]`: grows the test town and, with `cut`,
  bulldozes the plant; `TW` and `TH` set the board size.
