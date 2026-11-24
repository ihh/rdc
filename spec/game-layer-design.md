# A game layer for rdc: design study

Status: proposal. Nothing here is implemented in the compiler, runtime or
viewer. Section 8 lists which claims were measured with throwaway models and
which were only reasoned through.

## 1. Summary

The game layer is a set of optional predicates that sit beside `r/5` in a model
file. The compiler tabulates them into a `game` block in `model.json`, the way
`lib/rd_tools.pl` handles the painting-tool predicates. The WebAssembly module
is unchanged: compiling the Sokoban and tick-driven Snake models with and
without their `act/6` and `token/2` clauses gave byte-identical `model.wasm`
files and equal certificates.

The design rests on six decisions.

1. **The player is a conserved token in the cell state.** `token(player, S)`
   marks the states that carry the player. The compiler proves that every
   spontaneous and player-triggered outcome keeps the number of token-bearing
   cells, so exactly one cell is the player on every reachable board.
2. **Death changes the token's form.** A destroyed player becomes a wreck state
   that still carries the token, so the count stays 1 and game over is a test on
   the token's state.
3. **"The player ends at C or at D" needs no predicate.** Each outcome `(C,D)`
   holds the token in exactly one of its two cells, and a reaction event selects
   exactly one outcome. The conservation check establishes this.
4. **Player rules are two-cell rewrites outside the simulation.** `act/6` has
   the shape of `r/5` with a trigger and a direction in place of a rate. The
   game loop applies it between simulation slices and calls `touch` on each
   changed cell.
5. **Spontaneous rules report score through receipt cells.** A reaction writes
   a state such as `pop`, and the layer converts it to points at the next tick.
   The kernel gains no side channel.
6. **The game runs on a fixed tick.** Inputs are logged by tick index, and a
   seed plus the log replays the game exactly.

Of 35 classic games surveyed, 8 fit naturally, 16 fit with a specific trick, and
11 fit poorly (section 6).

One runtime defect blocks the design for any model using `clock/2,3`:
`runUntil` cannot stop those modules at the requested time. Section 5.2 gives
the measurements and a fix tested on a scratch copy.

## 2. Predicate vocabulary

All game predicates live in the model file and are ordinary pure Prolog, under
the same sandbox as the rest of the model. None of the proposed names collide
with a predicate in the current `models/` tree. A model with no game predicates
compiles as it does today.

### 2.1 Player identity

```prolog
token(Id, CellPattern).          % a cell matching CellPattern carries token Id
wreck(Id, CellPattern, Reason).  % subset of the token's states: destroyed, with a reason
```

A game may have several token identities: two players, or a head and a tail.
Each identity is conserved separately. A state carries at most one identity,
which the compiler checks.

```prolog
token(player, c(_, player)).
token(player, c(_, wait(_))).    % mid-push: still the player, ignoring move keys
token(player, dead).
wreck(player, dead, crashed).
```

### 2.2 Input and guards

```prolog
key(Name, BrowserCode).            % key(left, 'ArrowLeft').
tick_rate(60).                     % game ticks per wall-clock second
sim_rate(1.0).                     % simulated time units per wall-clock second
action(Name, TokenId, Guard).      % when Guard holds, try act/6 for Name at that token
```

A guard is a term over the logged input state, evaluated once per tick:

| Guard | Holds on a tick when |
|---|---|
| `pressed(K)` | K went down since the previous tick |
| `released(K)` | K went up since the previous tick |
| `held(K)` | K is down |
| `repeat(K, Delay, Interval)` | K was pressed, or has been held for `Delay + n * Interval` ms |
| `latest(K, Keys)` | K is the most recently pressed key among those in `Keys` still held |
| `cooldown(Name, Ms)` | action Name last changed the board at least Ms ago |
| `every(Ms)` | the tick index is a multiple of the period |
| `all(Guards)`, `any(Guards)`, `not(G)` | combinations |

Millisecond arguments are converted to whole ticks at compile time, so guards
use integer arithmetic and replay exactly. The phrase "it has been T ms since
the game responded to key X" is `repeat/3` for auto-repeat and `cooldown/2` for
a rate limit. The phrase "X was the most recent of {X,Y,Z}" is `latest/2`.

Four-way movement in which the newest held key wins:

```prolog
key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
action(go(D), player, all([latest(K, [up, down, left, right]), repeat(K, 180, 90)])) :-
    key_dir(K, D).
```

### 2.3 Player-triggered rules

```prolog
act(Action, Dir, A, B, C, D) :- Body.
```

The layer takes the token's cell `i` with state `A` and the neighbour `j` in
direction `Dir` with state `B`, and writes `(C,D)`. The first answer in clause
order wins, the convention `dir/3`, `clock/2,3` and `color/2` already use.
With no answer, nothing happens and the key press is spent. `Dir` may come from
the action name, as in `go(D)`, or from `A`'s own state, as in Snake's step.

All actions whose guards hold fire in `action/3` clause order within one tick.
Each reads the board left by the previous one, with no simulation between them.
This gives atomic multi-site updates, which tick-driven Snake uses to move its
head and tail together.

A rule that can occur spontaneously and on demand is written once in each
vocabulary:

```prolog
r(door(shut), X, door(open), X, 0.01).                  % opens by itself, slowly
act(use, D, P, door(shut), P, door(open)) :- faces_player(P, D).
```

### 2.4 Meters and receipts

```prolog
meter(Name, stock(Initial, Min, Max)).   % a number held by the layer, clamped
meter(Name, count(CellPattern)).         % derived: cells matching the pattern, each tick
gain(Action, Meter, N).                  % add N when Action changes the board
receipt(State, Meter, N, After).         % each State cell: add N to Meter, write After
```

A reaction has no way to call the layer, so `add N points to meter M` from a
spontaneous rule is written as a reaction that leaves a receipt state:

```prolog
r(b(_), enemy, empty, pop, 5.0).
receipt(pop, score, 100, empty).
```

The compiler checks that no `r/5` outcome with positive rate changes a receipt
state unless the model opts out, so each receipt is counted exactly once. In the
bullet model below, where bullets may hit a `pop`, the rule keeps the `pop` and
removes the bullet.

Population meters need no receipts. Boxes on goals is `count(c(goal, box))`.

### 2.5 Display

```prolog
show(Meter, Style, Label, Corner).
% Style:  number(Digits) | bar(Max, Color) | pips(Max, Color)
% Corner: top_left | top_right | bottom_left | bottom_right
```

```prolog
show(score, number(6), 'SCORE', top_left).
show(health, bar(100, '#e5484d'), 'HP', top_right).
show(lives, pips(5, '#ffd166'), '', top_right).
```

### 2.6 Ending the game

```prolog
over(Result, Condition, Message).    % Result: win | lose; first true clause in order wins
```

Conditions are `wreck(Id, Reason)`, `meter(M, le, N)`, `meter(M, ge, N)`,
`meter(M, eq, N)`, `after(Ms)`, and `all/1`, `any/1` over those.

```prolog
meter(misplaced, count(c(plain, box))).
over(win,  meter(misplaced, eq, 0), 'All boxes placed').
over(lose, wreck(player, crashed), 'You crashed').
over(lose, meter(health, le, 0),   'Out of health').
```

### 2.7 What runs where

| Part | Compiled by | Runs in | Touches the law of r/5? |
|---|---|---|---|
| `r/5`, `dir/3`, `clock/2,3`, worlds | existing pipeline | WebAssembly kernel | it defines it |
| `token/2`, `wreck/3` | new `lib/rd_game.pl`: state-to-token table, conservation proof | game loop reads the table | no |
| `act/6` | new: ground table on (action, dir, A, B) | game loop, between slices | intervenes only at tick boundaries |
| `action/3`, `key/2` | new: guard terms in JSON | game loop | no |
| `meter/2`, `gain/3`, `receipt/4`, `show/4`, `over/3` | new: JSON | game loop and page | receipts write cells at tick boundaries |

**Why the law and certificates are unchanged.** The certificates count the
instructions of one attempt in the emitted module, and the module is
byte-identical with or without the game clauses (measured, section 8). Between
two ticks the board evolves under the law of `spec/rdc-spec.tex` section 3. At a
tick the layer applies a deterministic map to the board, computed from the board
and the logged input. For Markov models the process restarts from the new state.
For clocked models the changed cells resample their clocks, the convention a
reaction already applies to a cell it changes. The bound M is untouched because
player rules have no rate and are never proposed by a kernel.

## 3. Mutual exclusion: how exactly one cell is the player

### 3.1 The two candidates

**Conserved token.** The player is part of a cell's state, and `token/2` names
the states that carry it. Rules can match the player like any other state, so a
boulder can crush it, a conveyor can carry it, and a pursuer can react to it.
The layer finds the player by scanning for token states.

**External cursor.** The layer holds `(x, y)` and the board has no player
state. Exclusivity is free, since there is one variable. Everything else costs
more. A spontaneous rule cannot see the player, so collisions become special
cases in the layer, and a conveyor cannot carry the player without the layer
inspecting which reaction fired, which the kernel does not report. A hazard
moving into the player's cell overwrites nothing and passes through it.

| Requirement | Conserved token | External cursor |
|---|---|---|
| Exactly one player | proved at compile time | by construction |
| Rules can see the player | yes | no |
| Spontaneous rules can move it | yes, found by the next scan | no |
| Spontaneous rules can kill it | yes, by a change of form | layer must test collisions each tick |
| Cost per tick | one scan, 0.15 ms at 256² | none |
| Suits a pointer that floats above the board | no | yes |

**Recommendation.** Use the conserved token for anything that occupies the
board. Keep an external cursor only for pointers that do not occupy a cell, as
in Missile Command or the painting tools.

### 3.2 The conservation check

For each token identity `I`, let `n_I(x)` be 1 if state `x` carries `I`, else 0.
The compiler checks every ordered pair `(a, b)` with `n_I(a) + n_I(b) <= 1` for
all `I`, and every outcome `(c, d)` of positive rate from `r/5`, and every entry
of `act/6`:

    n_I(c) + n_I(d) = n_I(a) + n_I(b)

**Theorem.** If the initial board has exactly one cell carrying `I`, every
reachable board does. *Proof.* An event rewrites two distinct cells `(i, j)`.
With one token on the board, that pair holds at most one, so the pair is in the
checked set and the event preserves the board's count. By induction on events
and player actions the count stays 1.

Restricting to pairs with at most one token is what makes the check usable.
Rules written with a general `X` often have meaningless outcomes on a pair of
two players, and that pair cannot occur.

The check needs every pair, including pairs with no token, since a rule could
create one from nothing. It costs `S²` table lookups for `S` states. Game models
are small: the largest here has 60 states and took 12 ms through the module's
`enumerate` export. The proposed budget is 10⁷ pairs, with rejection above it.

| Model | States | Pairs checked | Positive outcomes | Violations | `act/6` entries | Violations |
|---|---:|---:|---:|---:|---:|---:|
| `sokoban` | 23 | 429 | 224 | 0 | 32 | 0 |
| `snake_rd` | 53 | 2,520 | 656 | 0 | 2,544 | 0 |
| `snake_tick` | 60 | 3,247 | 80 | 0 | 4,208 | 0 |
| `bad_token` (negative control) | 3 | 8 | 3 | **2** | 0 | 0 |

The negative control has one rule that duplicates the player and one that
deletes it. The check reported both. A compile error should name the clause and
the pair, for example `p,rock -> empty,rock loses token player`.

Three other writers must respect the token:

- `init/2` and level loading must place exactly one token (checked at load).
- The painting tools must refuse to place or overwrite a token state. This is
  one test in the tool layer and needs no change to the tool predicates.
- Receipts must not carry a token, and their `After` state must not either
  (checked at compile time).

### 3.3 "The player ends at C" versus "at D"

A reaction `(A,B) -> (C,D)` that keeps the token has it in exactly one of `C`
and `D`. If `A` holds the player, `(player, none) -> (none, player)` moves it
and `(player, box) -> (wait(D), imp(D))` keeps it in place. Alternative fates
are alternative outcomes of the pair, and the jump process fires exactly one
event at a time, so the alternatives are mutually exclusive by the semantics:

```prolog
r(p, ice, ice, p, 3.0).    % the player slides onto the ice
r(p, ice, p, water, 1.0).  % or the ice breaks and the player stays put
```

These fire with probabilities 3/4 and 1/4. The conservation check covers each
outcome separately. The layer never needs to know which fired, because the next
scan finds the token wherever it landed.

### 3.4 When spontaneous rules move or destroy the player

- **Moved.** The token is found by the scan at the start of the next tick, and
  input applies there. A conveyor rule is an ordinary `r/5`.
- **Destroyed.** A rule that would delete the player fails the check, so the
  author must write the wreck form: `r(boulder, player, empty, dead, 5.0)`. The
  `over/3` clause then ends the game on the next tick.
- **Respawn with lives.** A layer operation `respawn(Id, Residue, SpawnState)`
  writes `Residue` over the wreck and `SpawnState` at the level's spawn cell in
  the same tick, preserving the count. If the spawn cell holds a token of another
  identity, the respawn waits a tick.
- **Busy states.** While the player is in a transient form such as `wait(D)`, no
  `act/6` clause matches, so input is dropped. A one-slot input buffer per action
  would retain the last press. This is a game-feel choice and is left off by
  default.

## 4. Game loop

### 4.1 Order within a tick

For tick `k` at simulated time `T_k = k * sim_rate / tick_rate`:

```
1. Input:    apply the log entries for tick k to the key state
2. Locate:   scan the grid for each token identity
3. Act:      for each action/3 clause in order, if its guard holds, apply act/6
             at the token, and call sim.touch on each changed cell
4. Simulate: sim.runUntil(T_{k+1})
5. Harvest:  convert receipt cells to meter changes, write After, touch
6. Meters:   recompute count meters
7. Over:     evaluate over/3 in clause order; stop on the first true clause
8. Render:   draw the grid and meters
```

Player events take effect at tick boundaries. At 60 ticks per second, an input
is delayed by at most one tick (16.7 ms), the same quantization as a game that
polls input once per frame.

Rendering can run at a different rate from the tick, and catching up after a
slow frame runs several ticks before one render. Wall-clock time decides how many
ticks run and never enters the state.

### 4.2 Exactness at the interruption

For modules with switching kernels (constant rates, no `clock/2,3`),
`runUntil(T)` stops the event-driven kernels exactly at T and leaves the next
event unmade. The uniformized kernel can overshoot by part of one attempt
spacing, `1 / (cells * deg * M)`.

A write then `touch(i)` restarts correctly under all four kernels. On an 8×8
idle board run to t = 1, with one cell then written to a state of total hazard
4 (exact mean wait 0.25, 40,000 replicates, standard error 0.0012):

| Kernel | Mean wait after the write |
|---|---:|
| uniformized | 0.2504 |
| clocked | 0.2496 |
| sum tree | 0.2509 |
| direct | 0.2509 |

An idle board also behaves correctly in these modules: with a stop time set,
time advances to T and later writes are processed.

### 4.3 Determinism and replay

A replay file holds the module hash, the seed, the initial board or level id,
and `[tick, key, down]` entries. The layer has its own seeded generator for
anything it randomizes, such as apple placement, so that layer draws never shift
the kernel's stream. Periodic grid hashes in the log detect divergence.

Replays were bit-identical on `snake_tick` (up to 60 steps) and `sokoban` (400 keys)
when the tick schedule was the same. Whether the frame slicing matters depends
on the kernel. Measured on rock-paper-scissors at 64², 60 frames, comparing one
`runUntil` per frame with three:

| Kernel | Same slicing | Different slicing |
|---|---|---|
| uniformized | identical | identical |
| clocked | identical | identical |
| sum tree | identical | **differs** |
| direct | identical | **differs** |
| auto (stayed uniformized in this run) | identical | identical |

The sum and direct kernels draw a fresh wait after a stop, so the stop times are
part of the trajectory. Both laws remain correct. A fixed tick makes the stop
times part of the replay, so replay is exact under every kernel. The README's
statement that "a seed gives one trajectory" holds for a fixed sequence of
`runUntil` calls.

## 5. Problems found in rdc

### 5.1 Summary

| Severity | Problem | Evidence |
|---|---|---|
| Blocks clocked games | `runUntil` cannot stop `clock/2,3` modules | t = 1,092 when asked for 1/60 |
| Blocks clocked games | Those modules reach t = +inf on an idle board and later writes never fire | measured |
| Performance | `touch` under the direct kernel rebuilds the whole tree | 3.19 ms per frame at 256² |
| Minor | `attempts` counts requested attempts when a stop ends a slice early | 2,457,600 attempts, 0 events |

### 5.2 `runUntil` on modules with `clock/2,3`

The `set_stop` export exists only in switching modules, and modules with
`clock/2,3` are not switching. `runUntil` then sizes a batch of events as if
every cell were active. With one bullet on a 256² board (clock mean 0.05),
`runUntil(1/60)` returned at **t ≈ 1,092**, across five seeds (1,090.7 to
1,094.3). The requested slice was overshot by a factor of about 65,000.

The same path produces infinite time. When no cell can act, the kernel sets the
time to +inf. A cell written afterwards resamples its clock from +inf, so it
never fires: in the test, the written cell was still in its initial state after
640 further events requested. The viewer's frame loop also calls `runUntil`, so
sparse clocked models should show the same jump there; this was read from the
code and not run in a browser.

**Fix, tested on a scratch copy.** The event kernel already compares against
global 35, so the fix exports the setter for clocked modules and uses it in the
runtime:

```prolog
% lib/rd_codegen.pl, replacing the non-switching branch
;   Clocked == true -> SwitchFns = [fn(15, [], [local_get(0), global_set(35)])],
                       SwitchExports = [export(set_stop, func, 31)]
;   SwitchFns = [], SwitchExports = [] ),
```

```js
// runtime/rd_runtime.mjs, in runUntil
if (this.x.set_stop) this.x.set_stop(T);
const n = this.x.set_stop && this.clocked ? cells : /* as before */;
finally { if (this.x.set_stop) this.x.set_stop(Infinity); }
```

With the patch:

- The one-bullet board stops at exactly t = 1/60.
- 4,000 seeds gave the same bullet positions at t = 2 whether run as 1 slice or
  120 (mean 39.55 hops, sd 1.59, equal position hash). A pending gamma event is
  kept across a stop, so slicing leaves the trajectory unchanged.
- An idle board stops at exactly t = 1 in 4,000 of 4,000 runs, and a cell written
  there then fires after a mean 0.2499 (exact 0.25).

The repository's test suite was not run against this patch.

### 5.3 `touch` under the direct kernel

`Simulation.touch` drops the tree for every kernel except `clocked`, so one
player write costs a full rebuild on the next run under `sum` or `direct`.
Measured at 256² with one write per 1/60 time unit:

| Kernel | ms per frame |
|---|---:|
| uniformized | 0.053 |
| clocked | 0.078 |
| sum tree | 0.211 |
| direct | 3.186 |

The direct figure is 19% of a 16.7 ms frame. Exported single-cell updates for the
sum and direct trees would remove the rebuild. The direct kernel's per-event
refresh code looks reusable for this, though that was not tried.

### 5.4 Attempt accounting

In a switching module, `run(n)` adds the requested `m` to `attempts` and
`sinceCheck` even when the stop time ends the slice early. Over 600 idle frames
on a 64² board, `attempts` reached 2,457,600 with 0 events. Time and the law are
unaffected. The kernel-choice cadence and any statistic derived from `attempts`
are distorted on sparse boards.

## 6. Survey of classic games

**Natural fit** means the mechanics are local and tolerate asynchronous timing,
given the vocabulary above. **Fit with a trick** means a specific encoding is
needed, and the table names it. **Poor fit** means the game's main mechanic
needs an extension from section 7.4 or lies outside a lattice model.

### 6.1 Natural fit (8)

| Game | Why it fits | Encoding |
|---|---|---|
| Tron | a moving head leaves a permanent trail | clocked head `h(D)`; `(h(D), empty) -> (trail, h(D))`; hitting anything gives the wreck form; one token per player |
| Bomberman | fuses and flames are local timers | bomb with a gamma clock; flame `f(D, Range)` copies forward with `Range - 1`; crates become receipts |
| Lemmings | many independent walkers with local rules | side world; walker state holds heading and job; digging and building are two-cell rewrites; the assigned job is an `act/6` at a cursor |
| The Powder Toy | the genre is cellular reaction rules | direct `r/5`, with the painting tools as the input |
| Pipe Dream | flow advances along placed pieces | pipe states with port sets; fluid front moves when ports match; placement through a cursor |
| Q*bert | hopping recolours the cell landed on | hex world; `act/6` moves the token and advances the destination's colour field; `count` meter for the win |
| Lode Runner | digging and refilling holes are local | side world; `(player, brick) -> (player, hole(K))` with a clocked countdown; pursuers climb a diffusing scent field |
| Gauntlet | swarms and generators with local pursuit | generators emit monsters at a rate; monsters follow scent; health meter from contact receipts; camera is display only |

### 6.2 Fit with a trick (16)

| Game | Obstacle | Trick |
|---|---|---|
| Sokoban | a push reads three cells | directed impulse on the box, and a `wait` form of the player (section 7.1) |
| Snake | head and tail must move together | retraction tokens, or a layer timer stepping both (section 7.2) |
| Boulder Dash | rolling off a rock reads a diagonal | falling is two-cell; a rock resting on a rock takes a sideways impulse that resolves or fizzles as in Sokoban |
| Chip's Challenge | block pushing and forced sliding | Sokoban impulse for blocks; ice is a tile that gives the token a heading and a fast spontaneous move |
| Pac-Man | pursuers navigate a maze | the player's cell emits a scent that diffuses along corridors, pursuers climb it; a timed meter flips their state to fleeing |
| Breakout | the paddle is several cells wide | paddle moves as a short snake (extend one end, retract the other in one tick); ball is a clocked particle in the Moore world; wall states encode their orientation so the rule can reflect the heading |
| Pong | same paddle and ball problem | as Breakout; a goal column writes a receipt |
| Centipede | a chain of segments follows its head | snake encoding per chain; a hit splits the chain by turning the next segment into a new head |
| Dig Dug | the digger reshapes terrain | digger writes tunnel behind it; pump is a short directed particle that adds to an enemy's inflation counter |
| Missile Command | the crosshair is off-board | external cursor; a click writes an explosion state that spreads for a fixed number of generations |
| Minesweeper | numbers read eight neighbours | counts computed once at level load and stored in the state; reveal of zero cells is a spreading wave |
| Qix | claiming an area needs a flood fill | when the line closes, a wave spreads from the enemy's cell marking its region; a timed sweep claims unmarked cells |
| Rogue | the world waits for the player | turn pacing: each accepted action runs a fixed simulated span; field of view needs the ray query of section 7.4 |
| SimCity | buildings are multi-tile, influence is global | demand and pollution are diffusing fields; multi-tile buildings are stamped by the layer and then behave as separate cells |
| Populous | terrain must stay smooth | height field with pair rules limiting the height difference to 1; raising land is an `act/6` at a cursor |
| Factorio | machines are multi-tile | belts are directed particle lanes with exclusion; machines are stamped footprints with one active cell |

### 6.3 Poor fit (11)

| Game | Reason | Smallest change that would help |
|---|---|---|
| Tetris | rigid rotating piece, full-row detection and row collapse | `stamp` for the piece and a row-sweep operation; at that point most of the game is in the layer |
| Dr. Mario | rigid two-cell capsule, and matching four in a line | `stamp`, plus a run-length query |
| Space Invaders | the whole formation steps in lockstep | `sweep` on a timer moves the formation exactly; bullets and shields are natural |
| Galaga | scripted curved flight paths | sprites outside the grid; only bullets remain on the lattice |
| Frogger | whole lanes shift together and carry the player | a per-row `shift` operation on a timer |
| Asteroids | continuous position, rotation and inertia | sub-cell physics, outside the model |
| Defender | continuous scrolling over a long world | camera plus sprites; the lattice could model only terrain |
| Super Mario Bros. | sub-tile physics, multi-tile sprites, scrolling | outside the model; terrain and items could be cells |
| R-Type | large rigid bosses, pixel collision, forced scrolling | ring-buffer scrolling handles the terrain; the rest is outside |
| Doom | ray-cast 3D view and continuous movement | outside the model; a lattice could drive monster and fire simulation behind it |
| Street Fighter II | frame-exact animation and hitboxes | outside the model |

## 7. Worked encodings

All rules in this section were compiled with `rdc.pl` unless marked otherwise.
Rates are per oriented bond. A state whose `dir/3` weight is all on one
direction `D` has total hazard `rate * deg` on that bond, so on the `vn` world a
rate of 12.5 is a hazard of 50 per time unit.

### 7.1 Sokoban

The two-cell restriction is met by splitting the push into an impulse on the box
and a following move by the player.

```prolog
cell(wall).
cell(c(G, O)) :- tile(G), obj(O).
tile(plain). tile(goal).
obj(none). obj(box). obj(player).
obj(imp(D)) :- direction(D).        % a box carrying an impulse toward D
obj(wait(D)) :- direction(D).       % the player, waiting to follow in direction D

dir(c(_, imp(D)), D, 1).
dir(c(_, wait(D)), D, 1).
dir(_, _, 0).                       % everything else is inert

% the impulse moves the box, or fizzles if the next cell is occupied
r(c(G, imp(_)), c(H, none), c(G, none), c(H, box), 12.5).
r(c(G, imp(_)), X, c(G, box), X, 12.5) :- blocks(X).

% the player follows into the vacated cell, or gives up
r(c(G, wait(_)), c(H, none), c(G, none), c(H, player), 12.5).
r(c(G, wait(_)), X, c(G, player), X, 12.5) :- settled(X).

blocks(wall).
blocks(c(T, O)) :- tile(T), obj(O), O \== none.
settled(wall).
settled(c(T, box)) :- tile(T).

token(player, c(_, player)).
token(player, c(_, wait(_))).

act(go(D), D, c(G, player), c(H, none), c(G, none), c(H, player)) :-
    tile(G), tile(H), direction(D).
act(go(D), D, c(G, player), c(H, box), c(G, wait(D)), c(H, imp(D))) :-
    tile(G), tile(H), direction(D).
```

**The race between dissipation and the push.** The obvious encoding gives the
impulse a constant decay rate δ alongside a push rate λ. Those are competing
channels, so a push into open space fails with probability δ/(λ+δ). With a 5:1
ratio, 40,000 isolated pushes succeeded in 0.8330 of trials (predicted 5/6 =
0.8333, standard error 0.0019). One push in six would silently do nothing.

The rules above remove the race by making the two channels exclusive on the
state of `B`. Dissipation applies only when `B` blocks, and the push applies only
when `B` is empty, so each configuration has one outcome.

**Why the `wait` state is needed.** The player must enter the box's old cell only
after the box has left, and must stay put if it could not. A push that moved the
player immediately would need to undo the move on a blocked push, which reads
three cells again. The `wait(D)` form holds the token until the impulse resolves:
if `B` becomes empty it moves in, and if `B` settles back to a box it returns to
`player`. While `B` is still `imp(_)`, neither rule matches and it waits.

**Remaining race.** If `B` is blocked by something that can move on its own, the
blocker may clear before the impulse fizzles, producing a late push with
probability c/(c+f) for clearing hazard c and fizzle hazard f. With c = 2 and
f = 50 that is 3.8%. This is an analytic figure. Static walls and boxes have
c = 0, so standard Sokoban is exact.

**Measured against an exact three-cell reference.** On 200 random 12×12 boards
with 300 random keys each (60,000 keys, 8,767 attempted pushes, of which 2,905
had a free cell behind the box), the board after each key settled matched the
reference in every case: 0 mismatches, box count constant, one token throughout.
Settling took a mean 0.050 time units and at most 0.28, polling every 0.02.

### 7.2 Snake

**What stochastic timing does to a synchronous head and tail.** If the head and
tail step as independent processes at the same rate λ, the length is
`L0 + N_head - N_tail`, a random walk with variance `2λt`. A compiled model with
λ = 10, L0 = 20 and 400 runs gave:

| t | Length sd (measured) | sd of the unconstrained walk | Runs at the minimum length 2 |
|---:|---:|---:|---:|
| 5 | 9.36 | 10 | 3.25% |
| 20 | 16.16 | 20 | 2.75% |

The measured sd is below the free walk's because the length cannot go below 2.
Gamma clocks reduce the variance by the shape factor and leave it growing with
t, so the length still drifts. Two encodings are safe.

#### Retraction tokens (pure reaction-diffusion)

Each segment stores pointers toward the head and the tail, because a rule cannot
otherwise tell which neighbour is next along the body. Each head step emits a
retraction token that runs to the tail. Eating emits none, which is the
lengthening.

```prolog
cell(empty). cell(apple). cell(wall). cell(t). cell(dead).
cell(h(D, T)) :- direction(D), direction(T).                 % heading, link to tail side
cell(s(H, T, K)) :- direction(H), direction(T), member(K, [0, 1]).  % K = 1: carries a token

dir(h(D, _), D, 1).
dir(s(_, T, 1), T, 1).
dir(_, _, 0).

r(h(D, T), empty, s(D, T, 1), h(D, O), 2.5) :- is_opposite(O, D).   % step, emit a token
r(h(D, T), apple, s(D, T, 0), h(D, O), 2.5) :- is_opposite(O, D).   % eat, emit none
r(h(D, T), X, dead, X, 2.5) :- direction(D), direction(T), crash(X).

r(s(H, T, 1), s(H2, T2, 0), s(H, T, 0), s(H2, T2, 1), 25.0) :-      % token runs tailward
    direction(H), is_opposite(H2, T), direction(T2).
r(s(H, T, 1), t, t, empty, 25.0) :- direction(H), direction(T).     % token retracts the tail

crash(wall). crash(t). crash(dead). crash(h(A, B)) :- direction(A), direction(B).
crash(s(A, B, K)) :- direction(A), direction(B), member(K, [0, 1]).

token(player, h(_, _)).
token(player, dead).
act(turn(D), D, h(_, T), X, h(D, T), X) :- direction(D), direction(T), D \== T, cell(X).
```

The invariant is `occupied cells - tokens = L`. A head step adds one cell and one
token, a retraction removes one of each, and eating adds a cell only. The tail
cannot detach, since it moves only when a token reaches it from the adjacent
segment. Visible length exceeds `L` by the tokens in flight.

Over 300 games (23,065 ticks, 275 apples, turns chosen at random) there were 0
violations of the token count, the length invariant, or the connectivity of the
body from head to tail. Visible length averaged 1.085 times nominal, and at most
6 tokens were in flight. All games ended in a crash, as expected with a random
pilot.

#### Layer timer with a bolus (exact length)

The two `step` actions below run in one tick, so head and tail move atomically.
A bolus created by eating travels by ordinary reaction rules, and a tail holding
it skips one contraction. This is the mechanic as originally proposed.

```prolog
cell(empty). cell(apple). cell(wall). cell(dead).
cell(h(D, T)) :- direction(D), direction(T).
cell(s(H, T, B)) :- direction(H), direction(T), member(B, [0, 1]).   % B = 1: bolus
cell(t(H, F)) :- direction(H), member(F, [0, 1]).                    % F = 1: fat tail

dir(s(_, T, 1), T, 1).
dir(_, _, 0).

r(s(H, T, 1), s(H2, T2, 0), s(H, T, 0), s(H2, T2, 1), 25.0) :-       % bolus runs tailward
    direction(H), is_opposite(H2, T), direction(T2).
r(s(H, T, 1), t(H2, 0), s(H, T, 0), t(H2, 1), 25.0) :-               % tail absorbs it
    direction(H), is_opposite(H2, T).

token(player, h(_, _)).  token(player, dead).  token(tail, t(_, _)).

act(turn(D), D, h(_, T), X, h(D, T), X) :- direction(D), direction(T), D \== T, cell(X).
act(step, D, h(D, T), empty, s(D, T, 0), h(D, O)) :- direction(T), is_opposite(O, D).
act(step, D, h(D, T), apple, s(D, T, 1), h(D, O)) :- direction(T), is_opposite(O, D).
act(step, D, h(D, _), X, dead, X) :- direction(D), cell(X), X \== empty, X \== apple.
act(step, D, t(D, 1), X, t(D, 0), X) :- direction(D), cell(X).       % fat: stay, slim down
act(step, D, t(D, 0), s(H, _, B), empty, t(H, B)) :-                 % contract
    direction(D), direction(H), member(B, [0, 1]).
```

Proposed bindings, which the test harness performed directly:

```prolog
action(step_head, player, every(125)).   % act(step, ...) at the head's heading
action(step_tail, tail,   every(125)).   % then at the tail's heading
```

The invariant is `L + boluses = L0 + apples eaten`, and `L` changes by 0 or +1 per
step. Over 300 games (7,120 steps, 292 apples, 279 completed growths) there were 0
violations of the invariant, of the 0-or-1 change, of the connectivity, or of
either token count. The random pilot never had more than one bolus in flight, so
queueing of several boluses was not exercised.

The head moves first, so a head entering the cell the tail is about to vacate
crashes. Reversing the two actions allows that move. That variant was not run.

**Choice.** Use the timer version for a game that should feel like Snake. The
token version is the demonstration that the mechanic survives with no global
synchrony at all.

### 7.3 Bullets

```prolog
cell(empty). cell(wall). cell(enemy). cell(pop).
cell(b(D)) :- direction(D).
dir(b(D), D, 1).
dir(_, _, 0).
clock(b(_), 16, 0.05).                    % hop time: Gamma, mean 0.05, CV 1/4

r(b(D), empty, empty, b(D), 5.0).         % rate * deg * mean = 1: every tick hops
r(b(_), enemy, empty, pop, 5.0).          % a hit leaves a receipt
r(b(_), wall, empty, wall, 5.0).
r(b(_), pop, empty, pop, 5.0).

% proposed: receipt(pop, score, 100, empty).
% proposed: act(fire, D, p(D), empty, p(D), b(D)).
```

Setting `rate = 1 / (deg * Mean)` makes each clock tick fire with probability 1,
so a bullet's speed is `1 / Mean` and its timing spread is set by the shape.

Over 4,000 runs the bullet made a mean 39.55 hops by t = 2 with sd 1.592. The
renewal approximations are 39.53 and 1.581. In a separate test (50 boards, 6,000
ticks, 9,452 enemies destroyed), the score from harvested receipts equalled the
enemies lost on every tick.

### 7.4 What cannot be expressed, and the smallest extension

| Missing capability | Why the current model lacks it | Smallest extension |
|---|---|---|
| Rigid multi-cell sprites | a reaction writes two cells | `stamp(Action, Offsets, From, To)`: all-or-none rewrite of a small template, applied in the game loop |
| Lockstep group motion | events are asynchronous | `sweep(Action)`: apply `act/6` to every matching cell against a copied board, O(cells) per use, on an `every/1` timer |
| Lane or row shift | same | `shift(Row, Dir)`, a special case of `sweep` with a much cheaper implementation |
| Scrolling | the world is a fixed torus | `camera(TokenId)` for display. Forced scrolling keeps the world fixed and rewrites the row at the seam as the camera passes it, O(width) per scrolled row |
| Exact global synchrony | the kernels are event-driven | `sweep` is the only route; a game that needs it everywhere gets little from the kernel |
| Long-range line of sight | rules see one neighbour | for the player: a layer query `ray(Dir, Range, Pattern)` as a guard. For agents: a fast directed "sight" particle, with latency proportional to distance |
| Connected-component or run-length tests | non-local | a layer query at tick boundaries, or a marking wave as in Qix |
| Sub-cell continuous physics | states are discrete and sites are fixed | outside the scope of this layer |

All of these run in the game loop, so each leaves the kernel and certificates as
they are. `stamp` and `sweep` must also pass the conservation check, on their
templates and per-cell rewrites respectively.

## 8. What was validated

Models and harness are in
`/private/tmp/claude-501/-Users-yam-ianholmes-org-games-cavern/d2d86dd3-db3a-47eb-bf38-25396e9ed4ce/scratchpad/game-study`,
outside the repository, and may be cleared. The models were compiled with
`swipl rdc.pl` from the working tree during concurrent compiler edits, and run
through a snapshot of `runtime/rd_runtime.mjs`.

**Run and measured:**

- Byte-identical `model.wasm` and equal certificates with and without `act/6`
  and `token/2` clauses (`sokoban`, `snake_tick`).
- Exhaustive token conservation on three models and one negative control.
- Sokoban against an exact reference; impulse race against its formula.
- Both safe Snake encodings under their invariants; the independent head and
  tail model against its predicted variance.
- Bullet timing and receipt accounting.
- `runUntil` stops, idle boards and post-write hazards under all four kernels.
- The `runUntil` patch, on a scratch copy of the compiler and runtime.
- Replay identity and the effect of frame slicing per kernel.
- Frame cost of `touch` and of the token scan.

**Prototyped by hand.** The harness applied `act/6` tables and token scans from
a throwaway tabulator, and drove ticks directly.

**Designed but not run:** `action/3` guards (`repeat`, `latest`, `cooldown`),
`meter/2` and `gain/3` as a system, `show/4`, `over/3`, `respawn`, input
buffering, turn pacing, `stamp`, `sweep`, `shift`, `camera`, `ray`. The fit
ratings in section 6 are analysis. Only Sokoban, Snake and the bullet mechanic
were built.

## 9. Implementation plan

Each step is independently useful and ends in a test.

**P0. Make `runUntil` exact for clocked modules.** Apply the patch of section
5.2. *Done when:* a sparse clocked model stops at T, an idle board stays finite,
a later write fires, and `make test` passes. This step is worthwhile without the
game layer, since it also affects the viewer.

**P1. Tokens and player rules.** Add `lib/rd_game.pl`, parallel to `rd_tools.pl`,
to tabulate `token/2`, `wreck/3` and `act/6` into `model.json`, with the
conservation check as a compile error. Add `runtime/rd_game.mjs` with the fixed
tick and steps 1 to 4 of the loop. *Done when:* the Sokoban model passes the
reference comparison through the real layer, the `bad_token` model is rejected
naming its clause, and `model.wasm` is unchanged by game clauses.

**P2. Input guards.** Add `key/2`, `action/3` and the guards. *Done when:* unit
tests on scripted key logs cover auto-repeat timing, most-recent-key order and
cooldowns, and Snake plays through `every/1`.

**P3. Meters, receipts and game over.** Add `meter/2`, `gain/3`, `receipt/4`,
`over/3` and the check on receipt states. Render `show/4` in the viewer. *Done
when:* the bullet receipt test passes through the layer and a Sokoban level can
be won.

**P4. Replay.** Add the input log, seeded layer generator and checkpoint hashes.
*Done when:* a recorded game replays to identical hashes under each kernel.

**P5. Kernel costs.** Add single-cell `touch` for the sum and direct trees and
correct the attempt accounting of section 5.4. *Done when:* a write costs
O(log cells) under every kernel and existing kernel tests pass.

**P6. Extensions, as games demand them.** In order of games unlocked per unit of
work: `camera`, `stamp` (Tetris, Dr. Mario, sprites), `shift` and `sweep`
(Frogger, Space Invaders), `ray` (roguelike sight), turn pacing.
