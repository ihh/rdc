# A game layer for rdc: design study

Status (2026-11-25): implemented, in `lib/rd_actions.pl`, `lib/rd_game.pl`,
`runtime/rd_game.mjs` and spec section H, with these changes from the study.
There is no control bit and no `npc_rate`: an NPC is a state whose own
reactions call its actions in ordinary Prolog
(`r(A,B,C,D,R) :- A = walker(npc), action(step,_,A,B,C,D,_)`), and the player
is a state of its own kind without them. A player's only edits are actions,
so `place/3` became an action spending from a stock meter (`refill/2`),
and `stamp`, `sweep` and `shift` were removed. Scoring is `gain(Meter, N)` in
the body of a reaction (counted by the kernel) or an action (applied by the
layer); `gain/3`, `cost/3`, `receipt/4` and `timer/4` are gone. `turns(Id)` waits
at each event of the player's clock (shape 1 for exponential waits).
`respawn/5` takes a trigger pattern. Also implemented: replay, the `ray/2`
guard with `transparent/1`, `sight/2` with `remember/1`, `view/2`, scrolling
(`scroll/2`, `strip_size/1`, `strip_cell/3`, `offscreen/1`), `icon/2,3` with
`rotate/2,3`, hex geometry, and `input/2` rates with `input_key/2`. Sections 2
and 3 below are the study as written, and still describe the control bit,
`npc_rate`, `place/3`, `stamp`, `sweep`, `shift`, `receipt` and `timer`.

## 1. Summary

The game layer is a sibling of the painting-tool layer (`lib/rd_tools.pl`,
`runtime/rd_tools.mjs`, section G of `spec/rdc-spec.tex`). Both layers edit the
board between simulation slices. Both compile to metadata in `model.json`, and
both leave the simulation framework and the law of section 3 unchanged. The tool
layer edits under a pointer. The game layer edits under one or more cursors
bound to keys and timers, and it adds meters and end conditions.

The design rests on seven decisions.

1. **An action is defined once.** `action(Name, Dir, A, B, C, D, Move)` names a
   two-cell rewrite, `(A,B) -> (C,D)` on the bond in direction `Dir`. `Move` says
   where a cursor ends up when a player applies it.
2. **An action is used two ways.** A key binding applies it at a player's cursor
   between slices. `npc_rate/3,4` turns the same action into ordinary `r/5`
   clauses at a designer-given rate. An NPC is then a particle that presses keys
   at random, and a player-controlled particle is the same particle with its
   random presses switched off.
3. **The player is a cursor.** A cursor is a coordinate pair held by the layer.
   Any state can sit under it. One cursor per player makes mutual exclusion
   trivial, because the player's position is one variable outside the board.
4. **Control is a site bit added by sugar.** When a model uses `npc_rate`, the
   compiler front end wraps every state as `k(Bit, S)`. Every rule copies each
   site's bit unchanged, and only the action-derived rules require bit 0. The
   layer sets bit 1 at the cursor's site, so the controlled cell takes no random
   presses. Wrapping is a source transformation, like `species/2` and
   `faces/2`. The kernels never learn about cursors.
5. **Edits reuse the tool layer.** A player action that places a particle goes
   through `overwrites/2` and draws on `supply/3`, the checks a brush placement
   passes. A cursor is a radius-0 brush driven by keys.
6. **Spontaneous rules report score through receipt cells.** A reaction writes
   a state such as `pop`, and the layer converts it to points at the next tick.
7. **The game runs on a fixed tick.** Inputs are logged by tick index, and a
   seed plus the log replays the game exactly.

A conserved player token in the cell state was considered and dropped. It ties
the player's identity to cell states and adds a compile-time check to the
simulation framework, which the cursor makes unnecessary.

Rates that depend on key presses globally are a separate decision with its own
cost to the certificates (section 2.10). The recommendation is to do without
them at first.

Of 35 classic games surveyed, 8 fit naturally, 16 fit with a specific trick, and
11 fit poorly (section 6).

One runtime defect remains for models using `clock/2,3`: `runUntil` cannot stop
those modules at the requested time (section 5.2).

## 2. Predicate vocabulary

All game predicates live in the model file and are ordinary pure Prolog, under
the same sandbox as the rest of the model. A model with no game predicates
compiles as it does today. None of the proposed names collide with a predicate
in the current `models/` tree.

### 2.1 Shared with the painting-tool layer, and new

| Piece | Tool layer today | Game layer |
|---|---|---|
| Edits between slices, `touch` on each changed site | `ToolBox.place` | reused for every cursor edit |
| May `New` replace `Old`? | `overwrites/2` | reused: a placing action passes the same test |
| Finite stock, refilled in simulated time | `supply/3`, `ToolBox.advance` | reused as ammunition; the stock can be shown as a meter |
| Placeable states | `palette/1` | unchanged; the game may declare an empty palette to disable free painting |
| One-cell predicate compiled over fields read | `overwrites/2` cases | reused for `follows/2` and the state tests in `over/3` |
| Compile to `model.json` | `compile_tools/3` | new sibling `compile_game/3` writing a `game` block |
| Source sugar expanded before compilation | `species/2`, `faces/2` | new: `npc_rate/3,4` to `r/5`, and the control bit |
| Where edits happen | the pointer, a disc of radius R | new: cursors |
| When edits happen | while the pointer is held | new: key bindings with guards, and timers |
| What an edit is | one state written over a disc | new: a named two-cell rewrite, or a placement |
| Meters, receipts, display, game over | none | new |

### 2.2 Actions

```prolog
action(Name, Dir, A, B, C, D, Move) :- Body.     % Move: stay | follow
place(Name, Dir, Particle).                      % a placement into the neighbour
```

An action is a rewrite of an ordered neighbour pair, in the same terms as `r/5`
with no rate. `Dir` is the direction from `A`'s site to `B`'s. `Move` matters
only when a player applies the action: `stay` leaves the cursor at `A`'s site
and `follow` moves it to `B`'s. The first answer in clause order wins, the
convention `dir/3`, `clock/2,3` and `color/2` already use.

```prolog
action(step, D, walker, empty, empty, walker, follow) :- direction(D).
action(turn(D), D, h(_, T), X, h(D, T), X, stay) :- direction(D), direction(T), D \== T, cell(X).
action(glide(D), D, A, B, A, B, follow) :- cell(A), cell(B).    % a free crosshair: moves, writes nothing
```

`place/3` is a radius-0 brush placement at the neighbour. It applies only if
`overwrites(Particle, Old)` holds and the particle's `supply/3` stock is at
least 1, exactly as `ToolBox.place` does now:

```prolog
supply(b(_), 12, 2.0).                    % twelve rounds, two per unit of simulated time
overwrites(b(_), empty).
place(fire, D, b(D)) :- direction(D).
```

### 2.3 Spontaneous use: `npc_rate`

```prolog
npc_rate(Name, A, Rate) :- Body.          % for any B
npc_rate(Name, A, B, Rate) :- Body.       % the rate may depend on B, for example on a scent field
```

`npc_rate` makes every cell in a state matching `A` behave as if a player
pressed the keys for action `Name` at random, at `Rate` per key. It is sugar for
`r/5` and is expanded before compilation, in one of three ways.

**Direction-free actions.** If the action's outcome for a given `(A, B)` is the
same for every `Dir`, as with `step` above, the expansion is the action's
rewrite as an `r/5` clause with the rate:

```prolog
npc_rate(step, walker, 0.5).
% expands to
r(walker, empty, empty, walker, 0.5).
```

A cell with default direction weights proposes each bond at the clause's rate,
so this is a random player pressing each of the `deg` direction keys at rate
0.5. Section 8 checks that the two have the same law.

**Actions whose direction the state carries.** If `Dir` is a function of `A`,
for example a heading field, the expansion also emits `dir/3` weights that face
that direction. It divides the rate by `deg`, because a faced bond has hazard
`rate * deg`.

```prolog
npc_rate(step, h(_, _), 8.0).
% expands to, for each heading D
dir(h(D, _), D, 1).  dir(h(_, _), _, 0).
r(h(D, T), empty, s(D, T, 0), h(D, O), 2.0) :- is_opposite(O, D).   % 8.0 / deg on the vn world
```

**Other actions are rejected.** If the outcome depends on `Dir` and `A` does
not determine it, `r/5` has no way to learn the direction. An example is
Sokoban's push, which writes `imp(D)`. The error names the action and suggests a
heading field in the state, with turning written as its own action.

If the state already has `dir/3` weights for other reasons, the generated
weights would conflict, and the expansion is rejected with both clauses named.

### 2.4 Player use: keys, timers and guards

```prolog
key_code(Key, BrowserCode).                    % key_code(right, 'ArrowRight').
key(Key, Name, Dir, Guard).                    % the player's cursor
key(Cursor, Key, Name, Dir, Guard).            % a named cursor
timer(Cursor, Ms, Name, Dir).                  % no key: every Ms of game time
tick_rate(60).                                 % game ticks per wall-clock second
sim_rate(1.0).                                 % simulated time units per wall-clock second
```

`Dir` is a direction index, or `own` to take the direction the state under the
cursor determines, as for a heading. A guard is a term over the logged input
state, evaluated once per tick:

| Guard | Holds on a tick when |
|---|---|
| `pressed` | the key went down since the previous tick |
| `released` | the key went up since the previous tick |
| `held` | the key is down |
| `repeat(Delay, Interval)` | the key was pressed, or has been held for `Delay + n * Interval` ms |
| `latest(Keys)` | the key is the most recently pressed among those in `Keys` still held |
| `cooldown(Ms)` | the binding last changed the board at least Ms ago |
| `all(Guards)`, `any(Guards)`, `not(G)` | combinations |

Millisecond arguments are converted to whole ticks at compile time, so guards
use integer arithmetic and replay exactly. The phrase "it has been T ms since
the game responded to key X" is `repeat/2` for auto-repeat and `cooldown/1` for
a rate limit. The phrase "X was the most recent of {X,Y,Z}" is `latest/1`.

Four-way movement in which the newest held key wins:

```prolog
key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
key(K, step, D, all([latest([up, down, left, right]), repeat(180, 90)])) :- key_dir(K, D).
```

When a binding fires, the layer takes the cursor's site `i` with state `A` and
the neighbour `j` in direction `Dir` with state `B`. It writes `(C, D)` through
`ToolBox` and moves the cursor by `Move`. With no matching clause, nothing
happens and the press is spent. All bindings whose guards hold fire in clause
order within one tick, and each reads the board left by the previous one with no
simulation between. This gives atomic multi-site updates. Tick-driven Snake
uses this to move its head and tail cursors together.

### 2.5 Cursors

```prolog
cursor(Id, Start).        % Start: at(X, Y), or first(Pattern) found on the initial board
follows(Id, Pattern).     % optional: see section 3.4
```

A game may have several cursors: two players, or the head and tail of one
snake. A cursor is a site index held by the layer and saved in the replay log's
checkpoints. `first(Pattern)` scans the initial board once, at load.

### 2.6 Meters and receipts

```prolog
meter(Name, stock(Initial, Min, Max)).   % a number held by the layer, clamped
meter(Name, count(CellPattern)).         % derived: cells matching the pattern, each tick
meter(Name, supply(Particle)).           % the tool layer's stock of Particle
gain(Name, Meter, N).                    % add N when a player applies action Name and it changes the board
receipt(State, Meter, N, After).         % each State cell: add N to Meter, write After
```

A reaction cannot call the layer, so a spontaneous rule that should add points
leaves a receipt state:

```prolog
r(b(_), enemy, empty, pop, 5.0).
receipt(pop, score, 100, empty).
```

Harvesting writes `After` over each receipt between slices. For each receipt to
be counted once, no `r/5` rule may change the receipt state. This is the model
author's responsibility, and the layer adds no check to the simulation
framework. Population meters need no receipts.

### 2.7 Display

```prolog
show(Meter, Style, Label, Corner).
% Style:  number(Digits) | bar(Max, Color) | pips(Max, Color)
% Corner: top_left | top_right | bottom_left | bottom_right
show(score, number(6), 'SCORE', top_left).
show(ammo, pips(12, '#ffd166'), '', top_right).     % meter(ammo, supply(b(0)))
```

### 2.8 Ending the game

```prolog
over(Result, Condition, Message).    % Result: win | lose; first true clause in order wins
```

Conditions are:

- `under(Cursor, Pattern)`: the state under the cursor matches
- `lost(Cursor)`: `follows/2` failed
- `meter(M, Op, N)`, with Op one of `le`, `ge`, `eq`
- `after(Ms)`
- `all/1`, `any/1`, `not/1` over these

```prolog
over(win,  meter(misplaced, eq, 0),             'All boxes placed').
over(lose, under(player, dead),                 'You crashed').
over(lose, not(under(player, c(_, player))),    'You were swept away').
```

### 2.9 What runs where

| Part | Expanded or compiled by | Runs in | Effect on the law |
|---|---|---|---|
| `r/5`, `dir/3`, `clock/2,3`, worlds | existing pipeline | WebAssembly kernel | defines it |
| `npc_rate/3,4`, control bit | new front-end sugar, to `r/5` and `dir/3` | WebAssembly kernel | adds ordinary reactions |
| `palette/1`, `tool*/4`, `overwrites/2`, `supply/3` | `lib/rd_tools.pl` | `runtime/rd_tools.mjs` | edits at slice boundaries |
| `action/7`, `place/3` | new `lib/rd_game.pl`: ground table on (name, dir, A, B) | game loop, through `ToolBox` | edits at tick boundaries |
| `key/4,5`, `timer/4`, `cursor/2`, `follows/2` | new: JSON | game loop | none |
| `meter/2`, `gain/3`, `receipt/4`, `show/4`, `over/3` | new: JSON | game loop and page | receipts are edits at tick boundaries |

**Why the law and certificates are unchanged.** Between two ticks the board
evolves under the law of `spec/rdc-spec.tex` section 3 for the expanded
program. At a tick the layer applies a deterministic map to the board, computed
from the board, the cursors and the logged input. Section G of the spec already
defines such edits for the tools. Player bindings have no rate and no kernel
proposes them. The expanded program is an ordinary rdc program, and its
certificate is the certificate of that program.

Game clauses that add no `r/5` produce a byte-identical `model.wasm` (measured,
section 8). `npc_rate` adds reactions, and the control bit adds one state bit.
For the walker in section 8 the bit raised the worst case from 281 to 295
instructions and the table size from 8,392 to 8,560 bytes, and left M at 0.52.

### 2.10 Rates that depend on key presses globally (a separate decision)

A model could let `r/5` rates read the input, as they read time:

```prolog
r(sail, water, water, sail, 2.0 * W) :- input(wind_key, W).   % W in {0, 1}, set by the layer
```

This costs the framework in three places:

- The bound M must cover the largest value of every input, so uniformization
  wastes the difference whenever the key is up.
- The event-driven kernels hold per-state rates in their trees, so every change
  of an input rebuilds them, O(cells) per key press.
- The certificate gains a branch per input-dependent outcome.

The simpler path needs none of this. A player action writes a mode field into a
cell, such as `sail(up)` to `sail(down)`, and that state's ordinary rules carry
the new rate. Global input-dependent rates should wait until a game needs a
board-wide response to a key.

## 3. The cursor and control

### 3.1 One cursor per player

The cursor is one site index per player in the layer. There is exactly one
player cell at every moment because there is one variable, so mutual exclusion
needs no proof and no property of the board. Two players are two cursors. Two
cursors may point at the same site, and whether that is allowed is game logic in
the actions.

The cursor says nothing about the state it points at. In Sokoban the cell under
the cursor holds the avatar state `c(_, player)`, which walls and boxes collide
with through ordinary rules. A crosshair points at whatever is there.

### 3.2 "The player ends at C" versus "at D"

The seventh argument of `action/7` says which:

```prolog
action(go(D), D, c(G, player), c(H, none), c(G, none), c(H, player), follow).   % ends at the neighbour
action(go(D), D, c(G, player), c(H, box),  c(G, wait(D)), c(H, imp(D)), stay).  % ends where it was
```

The first matching clause gives one outcome and one move, so the alternatives
exclude each other by construction.

### 3.3 Overriding random keypresses under the cursor

**Decision (2026-11-23).** While a cursor is bound to a site, the site takes no
action-derived (`npc_rate`) rules. Rules with no action bound, including every
ordinary `r/5` rule, still fire there. The first implementation uses the site
bit below. `npc_under_cursor/1` stays a later option.

If walkers have `npc_rate(step, walker, 0.5)`, a walker under the player's
cursor would keep taking random steps alongside the player's. The kernels must
not know about cursors, and a conservation check is ruled out. Three designs
were compared.

**Twin forms through a site bit (recommended).** When a model uses `npc_rate`,
the front end rewrites every state `S` as `k(Bit, S)` and every rule as follows:

```prolog
% written by the designer
cell(empty). cell(walker). cell(dead).
action(step, D, walker, empty, empty, walker, follow) :- direction(D).
npc_rate(step, walker, 0.5).
r(walker, X, dead, X, 0.02).

% after expansion
cell(k(K, S)) :- member(K, [0, 1]), base(S).
base(empty). base(walker). base(dead).
r(k(0, walker), k(Y, empty), k(0, empty), k(Y, walker), 0.5).   % from npc_rate: A's bit must be 0
r(k(X, walker), k(Y, Z), k(X, dead), k(Y, Z), 0.02).            % ordinary rule: bits copied site by site
```

Each rule keeps the bit of the site it belongs to: `A`'s bit goes to `C` and
`B`'s bit goes to `D`, so a bit never moves between sites by itself. The layer
sets bit 1 at a cursor's site when control starts and clears it when control
ends, with a `touch` each time. The controlled site then takes every ordinary
rule (the controlled walker still dies at rate 0.08) and no random presses. The
designer writes one particle, and any state can be controlled, because every
state has both forms. `dir/3`, `clock/2,3`, `color/2`, `init/2` and the tool
predicates are wrapped the same way, and the tools place bit 0 except at a
cursor's site.

Costs:

- **State space.** One bit per site, which doubles the number of legal states.
  The rdc compiler copies the bit as a field, so tables for ordinary rules do not
  grow. On the walker model: 3 states in 2 bits became 6 states in 3 bits, table
  bytes went from 8,392 to 8,560, the worst case from 281 to 295 instructions,
  and M stayed at 0.52.
- **Scope.** The bit is added only to models that use `npc_rate`. Putting it on
  every state is simpler than limiting it to particles with actions. With a
  limited bit, a site whose content changed from a particle without actions to
  one with them would lose its control until the next tick.

**A per-site rate mask in the runtime (rejected).** The kernel would read a
mask array before each action-derived outcome. That adds a load and a branch to
every attempt under every kernel, changes all four certificates, and makes the
event-driven trees depend on the mask. It puts cursors into the simulator.

**Both act (a designer option).** Leave the bit out and let the random presses
continue under the cursor, so the player's presses add to the NPC's. This is
right for drift, as with a boat that the current pushes while the player steers.
It is enabled by `npc_under_cursor(Name)` per action.

**Interaction with cursor moves.** A binding with `follow` writes `C` with bit 0
at the old site and `D` with bit 1 at the new one, so control moves with the
cursor in the same edit. `follows/2` does the same when its search moves the
cursor. A consequence of the site bit is that control belongs to the site:

- An NPC walker that steps into the cursor's site becomes controlled.
- A controlled avatar carried off the site by an ordinary rule becomes an NPC.

The latter is the reason to pair the bit with `follows/2` in games where rules
move the avatar.

### 3.4 When spontaneous rules change what is under the cursor

Ordinary rules can rewrite, destroy or carry away the avatar state under the
cursor, and the simulator cannot report it. The layer can respond in three ways,
none of which touches the simulator.

**The cursor stays put (the default).** The game reads the state under the
cursor at the next tick. Death is `over(lose, under(player, dead), ...)`. A
carried-away avatar leaves the cursor on whatever replaced it.

**The cursor follows a named state (`follows(Id, Pattern)`, opt-in).** After
each slice, if the state under the cursor no longer matches `Pattern`, the layer
looks at the sites within distance R (default 1). With exactly one match it moves
the cursor, and the control bit, there. With none or several it leaves both and
sets `lost(Id)`. Tracking fails whenever the avatar moves more than R cells in
one slice, with probability `P(Poisson(λΔ) > R)` for hop rate λ and slice Δ. A
snake head with hazard 10 per time unit measured:

| R | Slice Δ | Predicted loss per slice | Measured loss per slice | Ticks |
|---:|---:|---:|---:|---:|
| 1 | 1/30 | 0.0446 | 0.0428 | 6,429 |
| 2 | 1/30 | 0.0049 | 0.0051 | 17,991 |
| 1 | 1/60 | 0.0124 | 0.0127 | 18,800 |

`follows/2` therefore suits an avatar moved once after the board settles, as in
Sokoban, where it tracked 2,905 of 2,905 moves (section 7.1).

**The cursor moves by player actions only.** Motion that should carry the cursor
is written as a binding or a `timer/4` with `follow`, and is exact.

**Recommendation.** Keep the cursor put by default and read the state under it.
Write player motion as actions with `follow`, using `timer/4` for motion the
player does not press for. Use `follows/2` where a rule moves the avatar once
after the board settles.

### 3.5 Respawn and lives

`respawn(Id, Residue, SpawnState, Site)` writes `Residue` under the cursor,
writes `SpawnState` at `Site` (subject to `overwrites/2`), and moves the cursor
and its control bit there, all in one tick. Lives are a `stock` meter that the
same edit decrements.

## 4. Game loop

### 4.1 Order within a tick

For tick `k` at simulated time `T_k = k * sim_rate / tick_rate`:

```
1. Input:    apply the log entries for tick k to the key state
2. Act:      for each key/4,5 and timer/4 clause in order, if it fires, apply the action
             or placement at the cursor through ToolBox; touch each changed site;
             move the cursor and its control bit
3. Simulate: sim.runUntil(T_{k+1})
4. Follow:   for each cursor with follows/2, check the state under it and search if needed
5. Harvest:  convert receipt cells to meter changes, write After, touch; ToolBox.advance(dt)
6. Meters:   recompute count meters
7. Over:     evaluate over/3 in clause order; stop on the first true clause
8. Render:   draw the grid, cursors and meters
```

Player events take effect at tick boundaries. At 60 ticks per second, an input
is delayed by at most one tick (16.7 ms), the same quantization as a game that
polls input once per frame. Rendering may run at another rate. Wall-clock time
decides how many ticks run and never enters the state. The tool layer's spray,
whose count is drawn per wall-clock frame, would have to draw per tick from the
layer's generator for a game to replay exactly.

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

### 4.3 Determinism and replay

A replay file holds:

- the module hash and the seed
- the initial board or level id
- `[tick, key, down]` entries
- periodic checkpoints of the grid hash and cursor positions

The layer has its own seeded generator for anything it randomizes, so its draws
never shift the kernel's stream.

Replays were bit-identical on tick-driven Snake (up to 60 steps) and Sokoban
(400 keys) when the tick schedule was the same. Measured on rock-paper-scissors
at 64², 60 frames, comparing one `runUntil` per frame with three:

| Kernel | Same slicing | Different slicing |
|---|---|---|
| uniformized | identical | identical |
| clocked | identical | identical |
| sum tree | identical | **differs** |
| direct | identical | **differs** |
| auto (stayed uniformized in this run) | identical | identical |

The sum and direct kernels draw a fresh wait after a stop, so the stop times are
part of the trajectory, while both laws stay correct. A fixed tick makes the stop
times part of the replay, so replay is exact under every kernel. The README's "a
seed gives one trajectory" holds for a fixed sequence of `runUntil` calls.

## 5. Problems found in rdc

### 5.1 Summary

| Status | Problem | Evidence |
|---|---|---|
| **Open** | `runUntil` cannot stop `clock/2,3` modules | t = 1,092 when asked for 1/60, on the a1aee1f tree |
| Fixed in a1aee1f | an idle clocked board reached t = +inf, and later writes never fired | `Simulation.wake()` in `runtime/rd_runtime.mjs`; 2,000 of 2,000 writes now fire |
| Open (performance) | `touch` under the sum and direct kernels rebuilds the whole tree | 3.19 ms per frame at 256² for direct |
| Open (minor) | `attempts` counts requested attempts when a stop ends a slice early | 2,457,600 attempts, 0 events |

### 5.2 `runUntil` on modules with `clock/2,3` (open)

The `set_stop` export exists only in switching modules, and modules with
`clock/2,3` are not switching. `runUntil` then sizes a batch of events as if
every cell were active. With one bullet on a 256² board (clock mean 0.05),
`runUntil(1/60)` returned at **t = 1,092.46** on the a1aee1f compiler and runtime,
with no `set_stop` export. That overshoots the requested slice by a factor of
about 65,000. The viewer's frame loop also calls `runUntil`, so sparse clocked
models should jump there too. That was read from the code and not run in a
browser.

**Fix, tested on a scratch copy of the pre-a1aee1f tree.** The event kernel
already compares against global 35, so the fix exports the setter for clocked
modules and uses it in the runtime:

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

- The one-bullet board stopped at exactly t = 1/60.
- 4,000 seeds gave the same bullet positions at t = 2 whether run as 1 slice or
  120 (mean 39.55 hops, sd 1.59, equal position hash).
- An idle board stopped at exactly t = 1 in 4,000 of 4,000 runs, and a cell
  written there fired after a mean 0.2499 (exact 0.25).

The function index 31 and the runtime lines must be checked against a1aee1f,
since `wake()` now touches the same code. The repository's test suite was not
run against the patch.

### 5.3 `touch` under the sum and direct kernels

`Simulation.touch` drops the tree for every kernel except `clocked`, so one edit
costs a full rebuild on the next run under `sum` or `direct`. This affects tool
placements and game edits alike. Measured at 256² with one write per 1/60 time
unit:

| Kernel | ms per frame |
|---|---:|
| uniformized | 0.053 |
| clocked | 0.078 |
| sum tree | 0.211 |
| direct | 3.186 |

The direct figure is 19% of a 16.7 ms frame. Exported single-cell updates for the
sum and direct trees would remove the rebuild.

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
needs an extension from section 7.5 or lies outside a lattice model.

Many enemies in these games are the player's own particle with `npc_rate`: they
use the same movement actions the player's keys trigger, at designer-given
rates, optionally weighted by the state of `B` through `npc_rate/4`.

### 6.1 Natural fit (8)

| Game | Why it fits | Encoding |
|---|---|---|
| Tron | a moving head leaves a permanent trail | `action(step, own, h(D), empty, trail, h(D), follow)` on a `timer/4` for the player; rival cycles are the same particle with `npc_rate(step, h(_), R)` and a random `turn` action |
| Bomberman | fuses and flames are local timers | `place/3` drops a bomb from a `supply/3` stock; bomb has a gamma clock; flame `f(D, Range)` copies forward with `Range - 1`; enemies walk by `npc_rate` on the player's `step` action |
| Lemmings | many independent walkers with local rules | side world; each walker is an NPC on a `step` action with a heading; the cursor glides and assigns a job with an action on the walker under it |
| The Powder Toy | the genre is cellular reaction rules | `r/5` plus the painting tools; no game layer needed |
| Pipe Dream | flow advances along placed pieces | pipe states with port sets; the fluid front moves when ports match; a gliding cursor places pieces with `place/3` |
| Q*bert | hopping recolours the cell landed on | hex world; a `hop` action with `follow` recolours the destination; hopping enemies are NPCs on the same `hop` action |
| Lode Runner | digging and refilling holes are local | side world; `action(dig, D, P, brick, P, hole(K), stay)` with a clocked countdown; guards are NPCs on the player's movement actions, with `npc_rate/4` higher toward a rising scent field |
| Gauntlet | swarms and generators with local pursuit | generators emit monsters at a rate; monsters use the player's `step` action through `npc_rate/4` weighted by scent; contact receipts drain a health meter |

### 6.2 Fit with a trick (16)

| Game | Obstacle | Trick |
|---|---|---|
| Sokoban | a push reads three cells | directed impulse on the box, a `wait` form of the avatar, and `follows/2` (section 7.1) |
| Snake | head and tail must move together | a head cursor and a tail cursor stepped by one timer (section 7.2) |
| Boulder Dash | rolling off a rock reads a diagonal | falling is two-cell; a rock resting on a rock takes a sideways impulse that resolves or fizzles as in Sokoban; crushing writes `dead` under the cursor |
| Chip's Challenge | block pushing and forced sliding | Sokoban impulse for blocks; ice makes a timer repeat the last move with `follow` until the avatar leaves ice; patrolling creatures are NPCs on the movement action |
| Pac-Man | pursuers navigate a maze | the avatar state emits a scent that diffuses along corridors; pursuers are NPCs on the player's `step` action, with `npc_rate/4` increasing with the scent in `B`; a timed meter flips them to a fleeing state whose rate decreases with scent |
| Breakout | the paddle is several cells wide | a cursor at each end of the paddle, both moved by one key in one tick; the ball is a clocked particle in the Moore world, and wall states encode their orientation so the rule can reflect its heading |
| Pong | same paddle and ball problem | as Breakout; the opponent's paddle uses the same actions through `npc_rate`; a goal column writes a receipt |
| Centipede | a chain of segments follows its head | retraction-token chain (section 7.2), where the head's `step` is an `npc_rate` action; a hit splits the chain by turning the next segment into a new head |
| Dig Dug | the digger reshapes terrain | movement writes tunnel behind it with `follow`; the pump is `place/3` of a short directed particle that adds to an enemy's inflation counter |
| Missile Command | the crosshair is off the board | a gliding cursor; a click is `place/3` of an explosion state from a `supply/3` stock, which spreads for a fixed number of generations |
| Minesweeper | numbers read eight neighbours | counts computed once at level load and stored in the state; revealing a zero cell starts a spreading wave |
| Qix | claiming an area needs a flood fill | when the line closes, a wave spreads from the enemy's cell marking its region, and a timed sweep claims unmarked cells |
| Rogue | the world waits for the player | turn pacing: each accepted action runs a fixed simulated span, so monsters take on average their `npc_rate` times that span in moves; field of view needs the ray query of section 7.5 |
| SimCity | buildings are multi-tile, influence is global | demand and pollution are diffusing fields; multi-tile buildings are stamped by the layer and then behave as separate cells |
| Populous | terrain must stay smooth | height field with pair rules limiting the height difference to 1; raising land is an action at a gliding cursor; followers are NPCs on a `walk` action |
| Factorio | machines are multi-tile | belts are directed particle lanes with exclusion; machines are stamped footprints with one active cell |

### 6.3 Poor fit (11)

| Game | Reason | Smallest change that would help |
|---|---|---|
| Tetris | rigid rotating piece, full-row detection and row collapse | `stamp` for the piece and a row-sweep operation; at that point most of the game is in the layer |
| Dr. Mario | rigid two-cell capsule, and matching four in a line | `stamp`, plus a run-length query |
| Space Invaders | the whole formation steps in lockstep | `sweep` on a timer moves the formation exactly; bullets and shields are natural |
| Galaga | scripted curved flight paths | sprites outside the grid; only bullets remain on the lattice |
| Frogger | whole lanes shift together and carry the player | a per-row `shift` operation on a timer, which also moves any cursor in the row |
| Asteroids | continuous position, rotation and inertia | sub-cell physics, outside the model |
| Defender | continuous scrolling over a long world | camera plus sprites; the lattice could model only terrain |
| Super Mario Bros. | sub-tile physics, multi-tile sprites, scrolling | outside the model; terrain and items could be cells |
| R-Type | large rigid bosses, pixel collision, forced scrolling | ring-buffer scrolling handles the terrain; the rest is outside |
| Doom | ray-cast 3D view and continuous movement | outside the model; a lattice could drive monster and fire simulation behind it |
| Street Fighter II | frame-exact animation and hitboxes | outside the model |

## 7. Worked encodings

All `r/5` rules in this section were compiled with `rdc.pl`. The player actions
were tabulated by a throwaway script and applied by a throwaway layer, in the
earlier form `act(Name, Dir, A, B, C, D, Move)`, which has the same arguments as
`action/7`. The key bindings and the `npc_rate` expansion were not implemented:
the harness issued the actions directly, and the expanded `r/5` was written by
hand (section 8). Rates are per oriented bond. A state whose `dir/3` weight is
all on one direction has hazard `rate * deg` on that bond, so on the `vn` world a
rate of 12.5 is a hazard of 50 per time unit.

### 7.1 Sokoban

The push is split into an impulse on the box and a following move by the
avatar, so every `r/5` rule reads two cells.

```prolog
cell(wall).
cell(c(G, O)) :- tile(G), obj(O).
tile(plain). tile(goal).
obj(none). obj(box). obj(player).
obj(imp(D)) :- direction(D).        % a box carrying an impulse toward D
obj(wait(D)) :- direction(D).       % the avatar, waiting to follow in direction D

dir(c(_, imp(D)), D, 1).
dir(c(_, wait(D)), D, 1).
dir(_, _, 0).                       % everything else is inert

% the impulse moves the box, or fizzles if the next cell is occupied
r(c(G, imp(_)), c(H, none), c(G, none), c(H, box), 12.5).
r(c(G, imp(_)), X, c(G, box), X, 12.5) :- blocks(X).

% the avatar follows into the vacated cell, or gives up
r(c(G, wait(_)), c(H, none), c(G, none), c(H, player), 12.5).
r(c(G, wait(_)), X, c(G, player), X, 12.5) :- settled(X).

blocks(wall).
blocks(c(T, O)) :- tile(T), obj(O), O \== none.
settled(wall).
settled(c(T, box)) :- tile(T).

% game layer
cursor(player, first(c(_, player))).
action(go(D), D, c(G, player), c(H, none), c(G, none), c(H, player), follow) :-
    tile(G), tile(H), direction(D).
action(go(D), D, c(G, player), c(H, box), c(G, wait(D)), c(H, imp(D)), stay) :-
    tile(G), tile(H), direction(D).
key(K, go(D), D, all([latest([up, down, left, right]), repeat(180, 90)])) :- key_dir(K, D).
follows(player, c(_, player)).
meter(misplaced, count(c(plain, box))).
over(win, meter(misplaced, eq, 0), 'All boxes placed').
```

The model has no `npc_rate`, so it gets no control bit, and its `model.wasm` is
the same with or without the game clauses. The movement clause is direction-free,
so `npc_rate(go(_), c(_, player), R)` would expand for a second, wandering
avatar. The push clause writes `D` into the outcome, so the expansion would
reject it. A pushing NPC would need a heading field.

**The race between dissipation and the push.** The obvious encoding gives the
impulse a constant decay rate δ alongside a push rate λ. Those are competing
channels, so a push into open space fails with probability δ/(λ+δ). With a 5:1
ratio, 40,000 isolated pushes succeeded in 0.8330 of trials (predicted 5/6 =
0.8333, standard error 0.0019). One push in six would silently do nothing.

The rules above make the two channels exclusive on the state of `B`. Dissipation
applies only when `B` blocks, and the push only when `B` is empty, so each
configuration has one outcome.

**The `wait` state and the cursor.** The avatar must enter the box's old cell
only after the box has left, and stay put if it could not. The push therefore
leaves the cursor in place (`stay`) and puts the avatar in `wait(D)`. If `B`
becomes empty, the spontaneous `wait` rule moves the avatar in. After that slice
the cell under the cursor holds `none`, and `follows/2` finds the single
`c(_, player)` one cell away and moves the cursor there. If `B` settles back to a
box, the avatar returns to `player` under the cursor and nothing moves. While
the avatar is in `wait(_)`, no action matches, so move keys are ignored. The
search finds a unique match because the level has one avatar, which the level's
author ensures.

**Remaining race.** If `B` is blocked by something that can move on its own, the
blocker may clear before the impulse fizzles, producing a late push with
probability c/(c+f) for clearing hazard c and fizzle hazard f. With c = 2 and
f = 50 that is 3.8%. This is an analytic figure. Static walls and boxes have
c = 0, so standard Sokoban is exact.

**Measured against an exact three-cell reference, with the cursor.** On 200
random 12×12 boards with 300 random keys each, there were 60,000 keys and 8,767
attempted pushes, 2,905 of them into a free cell. After every key the board
matched the reference, and the cursor equalled the reference player position.
`follows/2` moved the cursor 2,905 times, once per successful push, and never
reported a lost or ambiguous search outside a pending push. Settling took a mean
0.050 time units and at most 0.28, polling every 0.02.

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
t.

#### Head and tail cursors on one timer (recommended for the player)

The head cell is the player's cursor, and a second cursor sits on the tail. Two
timers fire in one tick in clause order, so head and tail move atomically, and
each moves its own cursor with `follow`. A bolus created by eating travels by
ordinary reaction rules, and a tail holding it skips one contraction.

```prolog
cell(empty). cell(apple). cell(wall). cell(dead).
cell(h(D, T)) :- direction(D), direction(T).                         % heading, link to tail side
cell(s(H, T, B)) :- direction(H), direction(T), member(B, [0, 1]).   % B = 1: bolus
cell(t(H, F)) :- direction(H), member(F, [0, 1]).                    % F = 1: fat tail

dir(s(_, T, 1), T, 1).
dir(_, _, 0).

r(s(H, T, 1), s(H2, T2, 0), s(H, T, 0), s(H2, T2, 1), 25.0) :-       % bolus runs tailward
    direction(H), is_opposite(H2, T), direction(T2).
r(s(H, T, 1), t(H2, 0), s(H, T, 0), t(H2, 1), 25.0) :-               % tail absorbs it
    direction(H), is_opposite(H2, T).

% game layer
cursor(player, first(h(_, _))).
cursor(tail, first(t(_, _))).
action(turn(D), D, h(_, T), X, h(D, T), X, stay) :- direction(D), direction(T), D \== T, cell(X).
action(step, D, h(D, T), empty, s(D, T, 0), h(D, O), follow) :- direction(T), is_opposite(O, D).
action(step, D, h(D, T), apple, s(D, T, 1), h(D, O), follow) :- direction(T), is_opposite(O, D).
action(step, D, h(D, _), X, dead, X, stay) :- direction(D), cell(X), X \== empty, X \== apple.
action(step, D, t(D, 1), X, t(D, 0), X, stay) :- direction(D), cell(X).      % fat: stay, slim down
action(step, D, t(D, 0), s(H, _, B), empty, t(H, B), follow) :-             % contract
    direction(D), direction(H), member(B, [0, 1]).
key(K, turn(D), D, pressed) :- key_dir(K, D).
timer(player, 125, step, own).           % at the head's heading
timer(tail,   125, step, own).           % then at the tail's
over(lose, under(player, dead), 'You crashed').
```

Ordinary rules move only the bolus, so the cursors are exact without
`follows/2`. The invariant is `L + boluses = L0 + apples eaten`, and `L` changes
by 0 or +1 per step. Over 300 games (7,120 steps, 292 apples, 279 completed
growths), there were 0 violations of the invariant, of the connectivity from head
to tail, or of the cursors' positions. The random pilot never had more than one
bolus in flight, so queueing of several boluses was not exercised. The head
moves first, so a head entering the cell the tail is about to vacate crashes.
Reversing the two timers allows that move; that variant was not run.

The `step` action cannot serve an NPC snake through `npc_rate` alone, because
the tail's step is a separate cursor's action. NPC snakes use the next encoding.

#### Retraction tokens (for NPC chains)

Here the head's step is spontaneous, so it can be written as
`npc_rate(step, h(_, _), 10.0)` on an action that emits a retraction token. The
token runs to the tail, and eating emits none. Segments store pointers toward
the head and the tail, because a rule cannot otherwise tell which neighbour is
next along the body. The expanded `r/5`:

```prolog
cell(empty). cell(apple). cell(wall). cell(t). cell(dead).
cell(h(D, T)) :- direction(D), direction(T).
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
```

The board invariant is `occupied cells - tokens = L`. A head step adds one cell
and one token, a retraction removes one of each, and eating adds a cell only.
The tail moves only when a token reaches it, so it cannot detach. Over 300 games
(23,065 ticks, 275 apples), there were 0 violations of the length invariant or
of connectivity. Visible length averaged 1.085 times nominal, with at most 6
tokens in flight.

A player could steer such a chain by `turn` keys, with the cursor tracking the
head through `follows/2`. Tracking loses the head whenever one slice holds more
than R hops, which section 3.4 measured at one loss per 23 ticks for R = 1 and
Δ = 1/30. The encoding therefore suits NPC chains, as in Centipede.

### 7.3 An NPC walker and a player walker share one action

This model checks the claim of section 2.3 and the control bit of section 3.3.
It is the hand-expanded walker of section 3.3: `step` at `npc_rate` 0.5 per key,
and an ordinary death rule at 0.02 per bond (0.08 per cell).

**Same law.** One walker on an empty 64² board, run to t = 10, over 3,000 seeds
each. The NPC walker had bit 0 and moved by the expanded rule. The player walker
had bit 1, so it took no random steps, and the layer drew Poisson(0.5/60)
presses of each direction key per tick and applied `step` with `follow`. The
expected variance per axis is 2 × 0.5 × E[min(10, lifetime)] = 6.88, and the
expected survival is e^-0.8 = 0.449.

| Walker | Variance of x | Variance of y | Mean x | Mean y | Alive at t = 10 |
|---|---:|---:|---:|---:|---:|
| NPC (`npc_rate`) | 6.85 | 6.95 | -0.029 | -0.043 | 0.444 |
| player (random keys) | 6.58 | 7.20 | 0.010 | 0.017 | 0.446 |

The standard error of each variance is about 0.2 and of each survival fraction
0.009, so the two walkers agree with each other and with the prediction. Key
presses are quantized to the 1/60 tick, which these statistics do not detect.

**Control overrides random presses.** On 200 boards of 32² with 30% NPC walkers,
one walker had bit 1 and no keys were pressed for 20 time units (120,000 ticks).
The controlled site never held anything but its walker or, once it died, `dead`.
Exactly one site had bit 1 on every tick. The controlled walkers died 154 times
against an expected 159.6, so ordinary rules still applied to them. The NPC
cells changed 1,707,503 times over the same runs.

### 7.4 Bullets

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

% proposed game layer, not run
supply(b(_), 12, 2.0).
overwrites(b(_), empty).
place(fire, D, b(D)) :- direction(D).
key(space, fire, own, pressed).
receipt(pop, score, 100, empty).
```

Setting `rate = 1 / (deg * Mean)` makes each clock tick fire with probability 1,
so a bullet's speed is `1 / Mean`, and its timing spread is set by the shape. Over
4,000 runs a bullet made a mean 39.55 hops by t = 2, with sd 1.592. The renewal
approximations are 39.53 and 1.581. In a separate test (50 boards, 6,000 ticks,
9,452 enemies destroyed), the score from harvested receipts equalled the number
of enemies lost on every tick. Firing through `place/3`, `overwrites/2` and
`supply/3` was not run. Enemies that shoot back are NPCs with
`npc_rate(fire, ...)` on a `place`-style action, which would expand to an `r/5`
writing the bullet. Supply limits do not apply to NPCs, since the tool stock is
layer state.

### 7.5 What cannot be expressed, and the smallest extension

| Missing capability | Why the current model lacks it | Smallest extension |
|---|---|---|
| Rigid multi-cell sprites | a reaction writes two cells | `stamp(Name, Offsets, From, To)`: all-or-none rewrite of a small template at a cursor, in the game loop |
| Lockstep group motion | events are asynchronous | `sweep(Name)`: apply an action to every matching cell against a copied board, O(cells) per use, on a `timer/4` |
| Lane or row shift | same | `shift(Row, Dir)`, a special case of `sweep` that is much cheaper; cursors and control bits in the row move with it |
| Scrolling | the world is a fixed torus | `camera(Cursor)` for display. Forced scrolling keeps the world fixed and rewrites the row at the seam as the camera passes it, O(width) per scrolled row |
| Exact global synchrony | the kernels are event-driven | `sweep` is the only route, and a game that needs it everywhere gets little from the kernel |
| Long-range line of sight | rules see one neighbour | for the player: a layer query `ray(Dir, Range, Pattern)` as a guard. For NPCs: a fast directed "sight" particle, with latency proportional to distance |
| Connected-component or run-length tests | non-local | a layer query at tick boundaries, or a marking wave as in Qix |
| Sub-cell continuous physics | states are discrete and sites are fixed | outside the scope of this layer |

All of these are edits or queries in the game loop, so each leaves the kernel and
certificates as they are. A `stamp` or `sweep` is a layer edit and has no
spontaneous form. A designer who wants an NPC to use one writes the NPC's version
as ordinary rules.

## 8. What was validated

Models and harness are in
`/private/tmp/claude-501/-Users-yam-ianholmes-org-games-cavern/d2d86dd3-db3a-47eb-bf38-25396e9ed4ce/scratchpad/game-study`,
outside the repository, and may be cleared. The first round compiled models with
the tree before a1aee1f during concurrent edits and ran them through a snapshot
of `runtime/rd_runtime.mjs`. The cursor round and the walker round compiled with
the a1aee1f tree.

**Shared actions and control bit (walker round):**

- **Same law.** An NPC walker using `step` through the hand-expanded
  `npc_rate`, and a controlled walker driven by Poisson key presses at the same
  rate: axis variances 6.85 and 6.95 against 6.58 and 7.20 (predicted 6.88),
  survival 0.444 against 0.446 (predicted 0.449), 3,000 runs each.
- **Override.** A controlled walker among 30% NPC walkers took no random step in
  120,000 ticks. Its site was the only site with bit 1 throughout, and it died
  154 times against 159.6 expected.
- **Cost of the bit.** 3 to 6 states, 2 to 3 bits, 8,392 to 8,560 table bytes,
  worst case 281 to 295 instructions, M unchanged at 0.52.

**Cursor round (actions with `stay` or `follow`, `follows/2`):**

- **Module identity.** The cursor versions of Sokoban and both Snakes compile to
  `model.wasm` byte-identical to the earlier versions. The earlier versions were
  identical to the versions with all game clauses removed.
- **Sokoban against the reference.** 60,000 keys, 0 board and 0 cursor
  mismatches, 2,905 follow moves.
- **Tick-driven Snake.** 300 games, 7,120 steps, 0 violations; the cursors were
  always on the head and tail.
- **Retraction-token Snake.** Cursor loss under `follows/2` at three
  combinations of R and Δ, against the Poisson prediction.

**Earlier measurements that still hold**, since they involve only `r/5` and the
runtime:

- the impulse race (0.8330 against 5/6)
- the independent head and tail variance
- retraction-token Snake's board invariants
- bullet timing and receipt accounting
- `runUntil` stops, post-write hazards under all four kernels, replay and
  slicing per kernel
- frame cost of `touch`
- the `runUntil` patch on a scratch copy
- the clocked `runUntil` defect and the idle-board fix, both re-run on the
  a1aee1f tree

**No longer applicable:** the conservation-check results, its negative-control
model, and the timing of the token scan, which belonged to the token design.

**Designed but not run:**

- the `npc_rate` expansion as code, including its rejection rules and its
  `dir/3` generation for headed states (the walker's expansion was written by
  hand)
- the automatic wrapping of `dir/3`, `color/2` and the tool predicates
- `key/4,5` guards (`repeat`, `latest`, `cooldown`) and `timer/4`
- `place/3` with `overwrites/2` and `supply/3`
- `npc_under_cursor/1`
- meters as a system, `show/4`, `over/3`, `respawn/4`, turn pacing
- `input/2` rates
- `stamp`, `sweep`, `shift`, `camera`, `ray`

The fit ratings in section 6 are analysis. Only Sokoban, Snake, the walker and
the bullet mechanic were built.

## 9. Implementation plan

Each step is independently useful and ends in a test.

**P0. Make `runUntil` exact for clocked modules.** Port the patch of section 5.2
onto the a1aee1f runtime with `wake()`. *Done when:* a sparse clocked model stops
at T, a later write fires, and `make test` passes. This also fixes sparse clocked
models in the viewer.

**P1. Actions and cursors on the tool runtime.** Add `lib/rd_game.pl` beside
`rd_tools.pl` to tabulate `action/7`, `place/3`, `cursor/2` and `follows/2` into
a `game` block of `model.json`. Add `runtime/rd_game.mjs`, which owns the cursors
and the fixed tick and applies every edit through `ToolBox`. *Done when:* Sokoban
passes the reference comparison through the real layer with 0 board and cursor
mismatches, and `model.wasm` is unchanged by game clauses.

**P2. `npc_rate` and the control bit.** Add the front-end expansion (the three
cases of section 2.3, with rejections naming the clause) and the `k(Bit, S)`
wrapping of every reserved predicate. Make the layer set and clear the bit on
control and on cursor moves. *Done when:*

- The expanded walker matches the hand-written one of section 7.3, pair by pair,
  through `enumerate`.
- The NPC-against-player law test and the override test pass.
- The Sokoban push is rejected for `npc_rate` with a message naming `imp(D)`.

**P3. Key bindings and timers.** Add `key_code/2`, `key/4,5`, `timer/4` and the
guards. *Done when:* unit tests on scripted key logs cover auto-repeat timing,
most-recent-key order and cooldowns, and tick-driven Snake plays.

**P4. Meters, receipts and game over.** Add `meter/2` (including
`supply(Particle)`), `gain/3`, `receipt/4` and `over/3` with `under/2` and
`lost/1`, and render `show/4` in the viewer. *Done when:* the bullet receipt test
passes through the layer, and a Sokoban level can be won.

**P5. Replay.** Add the input log, the layer's seeded generator, per-tick spray
draws, and checkpoints of the grid hash and cursor positions. *Done when:* a
recorded game replays to identical checkpoints under each kernel.

**P6. Kernel costs.** Add single-cell `touch` for the sum and direct trees, and
correct the attempt accounting of section 5.4. *Done when:* an edit costs
O(log cells) under every kernel, which also speeds up the tools, and the existing
kernel tests pass.

**P7. Extensions, as games demand them.** In order of games unlocked per unit of
work: `camera`, `respawn/4`, `npc_under_cursor/1`, `stamp` (Tetris, Dr. Mario,
sprites), `shift` and `sweep` (Frogger, Space Invaders), `ray` (roguelike
sight), turn pacing. Consider `input/2` rates (section 2.10) only if a game needs
a board-wide response to a key.
