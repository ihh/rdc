# Everything in `r`: terminals, keys as rates, direction in the clause

A proposal (2026-11-26, revised after review the same day), before any of it
is built.

## The problem

A player's move and an NPC's move are the same rewrite, but the language
says them two ways: an NPC's is a reaction (`r/5`) inside the Markov
chain, its direction chosen by `dir/3` weights; a player's is a key
binding (`key/3`) calling `keypress/3`, which applies the first answer of a
`command/6` relation between slices of simulated time. So random and
controlled moves cannot be written alike, an uncontrolled player cannot be
written at all, and an agent's starting key distribution has nothing to
come from. And meters have become simulation state (gems' stones and
lives), which they were never meant to be.

## The model: a server and its terminals

- The **server** runs the simulation: the board and its reactions. It
  holds no meters.
- **Terminals** connect to it. Each has state (its cursor, its meters) and
  controls (a keyboard, the tool palette, a pointer for the tools). A
  terminal is driven by a person or by an agent. All terminals share the
  same palette and game definition; each runs the game's scripts for
  itself.
- No state is privileged: there is no "player state". What makes a cell a
  player is that a terminal's cursor is on it, and its state decides which
  keys it attends to. (Agents still choose a policy by the state under the
  cursor: `drive/3`.)

## The server

### Reactions: `r(A, B, C, D, R)` and `r(A, B, C, D, R, Dir)`

The sixth field is the direction: the rewrite of a cell holding A and its
neighbour in direction Dir, holding B, to (C, D), at rate R on that bond.
Dir may be bound by the head or the body; `r/5` acts on every bond. `dir/3`
and `faces/2` are removed: a weight is a per-bond rate, written directly.
With q(a, b, d; c, e) the sum of the rates of distinct answers with
direction d (an `r/5` answer counting for every d), the generator is

  (𝓛f)(x) = Σ_i Σ_d Σ_(c,e) q(x_i, x_(i⊕δ_d), d; c, e) · [ f(x^(i, i⊕δ_d)_(c,e)) − f(x) ].

Clocks (`clock/2,3`) are unchanged: a clocked site attempts after its
gamma delay and fires (d, c, e) with probability μ_s q(s, x_(i⊕δ_d), d; c, e),
which is the present rule with the uniform direction draw folded into q
(the present rule draws d with probability p_s(d) = w(s,d)/Σw and fires
with probability k μ_s q; with uniform weights that is μ_s q).

### Rates: time basis functions with key coefficients

Two kinds of input to a rate:

- **Time basis functions** (`time_basis/3`, as now): G_b(t), including the
  spike basis.
- **Key indicators**, functions of the site and the moment:
  - `key(K, G)`: G is 1 at a site holding a cursor whose terminal holds key
    K, or has pressed K since the site last updated (a tap is latched until
    then); 0 elsewhere. A site **updates** at an event that has it as
    either end, or at its clock's attempt if it is clocked.
  - `idle(G)`: G is 1 at a site holding no cursor, 0 at one that holds a
    cursor.

The rule: **a rate is linear in the time basis functions, and its
coefficients are multilinear polynomials in the key indicators**,

  R = c_0(κ) + Σ_b c_b(κ) G_b(t),   κ the key indicators.

Chords are products: `R = 10 * Up * Left` moves only while both are held;
`1 - G` is "not held". A multilinear polynomial in 0/1 indicators can
express any Boolean function of them, so every key condition is a rate.
The compiler checks R ≥ 0 at every corner of the indicators it uses
(skipping corners that cannot occur: `idle` = 1 excludes every key = 1),
and takes the bound from the largest corner. An inhomogeneous process that
runs only while idle is `R = A * G_idle + C * G_idle * G_b(t)`.

Indicators change only at tick boundaries, so they are piecewise constant
and a rate that reads them is sampled exactly by thinning, as `input/2` is
now. A held key makes the cell respond at a finite rate (exponential
waits), or at its clock: responsiveness is a property of the cell. `input/2`
and `input_key/2` become special cases and go. Key-dependent clauses can
fire only where a cursor is, so the kernel evaluates them at cursor sites
alone; idle clauses sit in the ordinary tables, rejected at cursor sites.

### Side effects: messages to terminals

A proof's side effects are messages to terminals, never server state:

- `gain(M, N)`: add N to meter M of the terminal whose cursor is at A (the
  primary cell); nothing if none is.
- `all_gain(M, N)`: add N to meter M of every connected terminal.
- `swap`: any cursor at A moves to B, and any cursor at B to A (replaces
  `move(Id)`).
- `remove(source)`, `remove(target)`: remove the cursor at A, or at B. The
  terminal is told its cursor is gone. "A eats B" is `remove(target), swap`.

Cursors never share a cell: the server declines a request to place a
cursor on a cell that holds one.

## The terminals

### What a terminal may ask of the server

- read and write cells; count cells matching a pattern;
- place its own cursor (refused on a cell that holds one), remove it, read
  its position (after removal: its last position, with a flag that it is
  gone), and test whether a cursor is at a cell (yielding that cursor's id,
  a placeholder for messaging between terminals later);
- pause and resume (only the terminal that paused may resume);
- spray a tool along a line from (X1, Y1) to (X2, Y2) over time T (so that
  a drag stays a line when the network lags), or implement a tool itself
  with reads and writes;
- send its key state.

### What a terminal does for itself

- **Meters:** scores and supplies, its own state. The server never sees
  them; a supply limits the terminal's own spraying.
- **Timers** (`happen/3`, as now): the terminal's, not the server's. Wins,
  losses and respawns are timers that check meters, cell counts, and
  whether the cursor is placed.
- **Presentation:** messages, and later, for instance, a colour filter over
  the board as a function of the time basis functions.

Death is the removal of a terminal's cursor; the cell is then idle unless
another cursor moves there. A respawn is a terminal script: show a message,
take a life from the meter, place the cursor on a cell holding no cursor,
then write the player's state there (in that order, so that no other
terminal can move a cursor onto the new player first).

### What goes away

`key/3` (every binding in the bundled models applies a command; none does
anything else), `keypress/3`, the `command/6` convention (commands become
ordinary helper relations), the key guards, `dir/3`, `faces/2`, `input/2`,
`input_key/2`, `move(Id)`, stock meters as simulation state, and the
split between moves inside the chain and edits outside it.

## What it gives

- An NPC and a player of the same kind are the same clauses, switched by
  `idle` or `key`.
- An uncontrolled player is its idle rates.
- An agent's actions are its terminal's keys, and its starting policy is
  the idle rates: where a clause offers a move at R_key under `key(K)` and
  R_idle under `idle`, the agent starts holding K with probability
  R_idle / R_key.
- Multiplayer is several terminals, each running the same scripts.

## Gems, rewritten

```prolog
cell(rock). cell(floor). cell(gem). cell(stone). cell(hurt).
cell(player(S)) :- between(0, 3, S).                  % stones in hand
cell(h(D)) :- direction(D).

% hunters crawl toward their heading, turn at random, catch a player they face
r(h(D), floor, floor, h(D), 2, D).
r(h(D), X, h(E), X, 1.2, D) :- cell(X), direction(E), E \== D.
r(h(D), player(_), h(D), hurt, 16, D) :- remove(target).
r(stone, X, floor, X, 0.025) :- cell(X).              % stones crumble
r(hurt, X, floor, X, 0.25) :- cell(X).                % so does the skull

% the player's rewrites (ordinary relations)
step(player(S), floor, floor, player(S)) :- swap.
step(player(S), gem, floor, player(S)) :- swap, gain(gems, 1).
drop(player(S), floor, player(S1), stone) :- S > 0, S1 is S - 1.

% a held key: ten responses a second toward it; idle: a wander, rare drops
r(A, B, C, D, R, Dir) :- step(A, B, C, D), direction(Dir),
    ( key_dir(K, Dir), key(K, G), R = 10 * G ; idle(G), R = 0.5 * G ).
r(A, B, C, D, R, Dir) :- drop(A, B, C, D), direction(Dir),
    ( drop_key(K, Dir), key(K, G), R = 10 * G ; idle(G), R = 0.01 * G ).
% a stone back in hand every four seconds (0.0625 on each of four bonds)
r(player(S), X, player(S1), X, 0.0625) :- cell(X), S < 3, S1 is S + 1.

% the terminal: meters, respawn, endings
meter(gems, stock(0, 0, 999)).
meter(left, count(gem)).
meter(lives, stock(3, 0, 3)).
happen(inf, respawn, 20) :- removed, measure(lives, L), L > 1, gain(lives, -1),
    say('Caught!'), free_cell_near(2, 2, X, Y), place(X, Y), write(X, Y, player(3)).
happen(inf, lost, 20) :- removed, measure(lives, L), L =< 1, finish('The hunters caught you').
happen(inf, won, 20) :- count_type(gem, 0), finish('Every gem collected').
```

(The hunters' rates are the present ones made per bond: crawling 0.5 × 4,
turning 0.3 × 4 for each new heading, catching 4 × 4. Stones in hand are
the player's state; the display shows them with the meter kind below.)

## Decisions for review

1. **Names of the built-ins.** `key(K, G)` and `idle(G)` in reaction
   bodies (free now that `key/3` goes), the terminal's `removed` and
   `place(X, Y)` (no cursor id: a terminal places its own), `swap`,
   `remove(source)`, `remove(target)`, `all_gain/2`.
2. **Showing cell state on the terminal.** Stones in hand are the player's
   state; the display needs to read it, e.g. a meter kind
   `at(Pattern, Value)` reading the cell under the terminal's cursor:
   `meter(stones, at(player(S), S))`. It is read-only presentation, not
   simulation state.
3. **`turns/1`.** Turn-based play becomes a terminal property: the server
   waits while that terminal's cursor cell is ready to update and a key is
   latched or held. Check against the dungeon.
4. **Several terminals' scripts** run in a fixed order each tick
   (terminal id order), so a replay is deterministic.

## Migration

Rewritten, and their trained agents discarded: every model using `dir/3` or
`faces/2` (dungeon, gems, pusher, runtumble, sand, and the tests
faces_down, headed, mute_dir, pointer, reject_time_dir, turns, walker);
every game with key bindings (dungeon, gems, pusher, and the tests arcade,
corridor, duo, game, headed, paced, turns); the stock meters that are
simulation state (gems' stones and lives, the dungeon's lives and bolts,
pusher's lives and blocks); `input_key/2` (arcade). The training
environment changes little: an agent is a terminal and presses keys.

## Work, in order

1. Spec text: §2 (`r/6`, `key/2`, `idle/1`, the coefficient rule), §3 (the
   generator with q(·, ·, d; ·, ·)), §H rewritten around server and
   terminals.
2. Compiler: `r/6` and direction-indexed tables; key indicators as
   multilinear coefficients with the corner check and bound; side effects
   as terminal messages; rejection of `dir/3`, `key/3`, `move/1`.
3. Runtime: terminals (cursor, meters, keyboard, timers), the latch, key
   clauses evaluated at cursor sites, cursor exclusivity, the line spray.
4. Models migrated; the corridor and gems retrained.
5. Agents: starting policy from the idle rates.
