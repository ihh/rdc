# Everything in `r`: keys as rates, direction in the clause, meters as outputs

A proposal (2026-11-26), for review before any of it is built.

## The problem

A player's move and an NPC's move are the same rewrite, but the language
says them two ways. An NPC's move is a reaction (`r/5`), inside the
Markov chain, with its direction chosen by `dir/3` weights and every
answer an event. A player's move is a key binding (`key/3`) whose goal
calls `keypress/3`, which applies the first answer of a `command/6`
relation between slices of simulated time. So random and controlled
commands cannot be written alike, an uncontrolled player cannot be
written at all, and an agent's starting key distribution has nothing to
come from. Meanwhile meters have become simulation state (gems' stones and
lives gate what the player can do), which needs an affordability rule the
reactions do not have.

## The proposal

Three changes, and what follows from them.

### 1. Direction is a sixth field of `r`

`r(A, B, C, D, R, Dir)`: the rewrite of a cell holding A and its
neighbour in direction Dir, holding B, to (C, D), at rate R on that bond.
Dir may be bound by the head or the body; `r/5` is `r/6` on every bond.

The generator becomes

  (𝓛f)(x) = Σ_i Σ_d Σ_(c,e) q(x_i, x_(i⊕δ_d), d; c, e) · [ f(x^(i, i⊕δ_d)_(c,e)) − f(x) ]

where q(a, b, d; c, e) sums the rates of the distinct answers with that
direction (an `r/5` answer counts for every d). `dir/3` and `faces/2` are
removed: a static weight is a per-bond rate, written directly. Rates are
then per bond, so a model moving from `dir/3` multiplies each rate by
k · w(s, d) / Σ_d′ w(s, d′) (k the number of directions). Clocked case: a
site attempts at its clock and draws a bond and an outcome in proportion
to the per-bond rates, against the bound.

The kernel indexes by direction only the clauses that bind Dir.

### 2. Keys and idleness are inputs to rates

Two reserved basis functions, used in rates as `basis/2` is now:

- `basis(key(K), G)`: G is 1 at a site whose cursor's channel holds key K,
  or pressed K since the cell last responded to it (a tap is latched until
  a clause using `key(K)` fires there), and 0 elsewhere.
- `basis(idle, G)`: G is 1 at every site except one whose cursor's
  channel has a driver (a person or an agent).

They change only at tick boundaries, so they are piecewise constant, and a
rate that reads one is sampled exactly by thinning against its bound at 1,
as `input/2` is now. A held key makes the cell respond at a finite rate
(exponential waits), or at its clock if it has one: responsiveness is a
property of the cell, like any rate. No spikes. The guards `repeat`,
`cooldown` and `latest` become unnecessary (the rate or clock is the
repeat; two held keys compete). `input/2` and `input_key/2` become
special cases and can go.

Key clauses can fire only at cursor sites, so the kernel evaluates them
there alone; idle clauses sit in the ordinary tables, rejected at driven
cursor sites.

### 3. Meters are outputs of the simulation

The simulation may add to meters (`gain/2`) but never reads them. Readers
are the game layer (display, rewards, endings) and the tools. Two kinds
remain, sharing one predicate: scores (written by gains) and supplies
(spent by painting, restocked). Anything that gates what a cell can do
lives in its state. One more meter kind, `at(Cursor, Pattern, Value)`,
reads a cursor's state for display: `meter(lives, at(player, player(_, L), L))`.

### What goes away

`dir/3`, `faces/2`, `keypress/3`, the `command/6` convention (commands
become ordinary helper relations), key goals that apply commands, the key
guards other than plain holding, `input/2` and `input_key/2`, and the
split between moves inside the chain and edits outside it. `key/3` stays
for goals that are not two-site rewrites: messages, restarts, painting.

### What it gives

- An NPC and a player of the same kind are the same clauses, switched by
  `idle` or `key(K)`.
- An uncontrolled player is its idle rates: attract mode, an empty seat in
  multiplayer.
- An agent's actions are the key indicators, and its starting policy
  follows from the idle rates. Where a clause offers a command both ways,
  at rate R_key on `key(K)` and R_idle on `idle`, the agent starts holding
  K with probability R_idle / R_key, so it begins as the designer's
  uncontrolled player. No `press_prior` option is needed.
- The affordability rule for reactions is not needed: a cell without
  stones has no drop rewrite.

## Gems, rewritten

```prolog
cell(rock). cell(floor). cell(gem). cell(stone).
cell(player(S, L)) :- between(0, 3, S), between(1, 3, L).   % stones in hand, lives
cell(hurt(L)) :- between(0, 2, L).                           % caught; L lives left
cell(h(D)) :- direction(D).

% hunters crawl toward their heading, turn at random, catch a player they face
r(h(D), floor, floor, h(D), 2, D).
r(h(D), X, h(E), X, 1.2, D) :- cell(X), direction(E), E \== D.
r(h(D), player(_, L), h(D), hurt(L1), 16, D) :- L1 is L - 1.
r(stone, X, floor, X, 0.025) :- cell(X).                    % stones crumble

% the player's rewrites (ordinary relations)
step(player(S, L), floor, floor, player(S, L)) :- move(player).
step(player(S, L), gem, floor, player(S, L)) :- move(player), gain(gems, 1).
drop(player(S, L), floor, player(S1, L), stone) :- S > 0, S1 is S - 1.

% held keys: ten responses a second toward the key; idle: a wander, rare drops
r(A, B, C, D, R, Dir) :- step(A, B, C, D), direction(Dir),
    ( key_dir(K, Dir), basis(key(K), G), R = 10 * G
    ; basis(idle, G), R = 0.5 * G ).
r(A, B, C, D, R, Dir) :- drop(A, B, C, D), direction(Dir),
    ( drop_key(K, Dir), basis(key(K), G), R = 10 * G
    ; basis(idle, G), R = 0.01 * G ).
% a stone back in hand every four seconds (0.0625 on each of four bonds)
r(player(S, L), X, player(S1, L), X, 0.0625) :- cell(X), S < 3, S1 is S + 1.

% the game layer: respawn, endings, meters
happen(inf, respawn, 20) :- locate(player, X, Y), read(X, Y, hurt(L)), L > 0,
    write(X, Y, floor), write(2, 2, player(3, L)), place(player, 2, 2).
happen(inf, lost, 20) :- locate(player, X, Y), read(X, Y, hurt(0)), finish('The hunters caught you').
happen(inf, won, 20) :- count_type(gem, 0), finish('Every gem collected').
meter(gems, stock(0, 0, 999)).                      % a score
meter(left, count(gem)).
meter(lives, at(player, player(_, L), L)).
meter(stones, at(player, player(S, _), S)).
```

(The hunters' rates are the present ones made per bond: crawling 0.5 × 4,
turning 0.3 × 4 for each new heading, catching 4 × 4.)

## Decisions for review

1. **Taps.** Latched until the cell responds (proposed), or held only (a
   tap shorter than the response time may do nothing).
2. **What counts as driven.** A channel with a source attached (a person
   who has joined, an agent), or also a person's channel idle for N
   seconds.
3. **Several answers.** Rates of distinct answers add, as now. Nothing
   needs a first-answer rule once `keypress/3` is gone.
4. **The respawn and endings** stay triggers, since they write away from
   the pair (the start corner) and end the game. Alternatively the start
   corner could be a state that absorbs a hurt player, but that is not
   local either.
5. **`r/3` site reactions** with directions in the model: allowed once
   direction is per clause (today a model with `dir/3` cannot have them).
6. **Names.** `basis(key(K), G)` and `basis(idle, G)`, or dedicated
   built-ins (`key(K, G)` would clash with `key/3`).

## Migration

Every model using `dir/3` or `faces/2` (dungeon, gems, pusher, runtumble,
sand, and the tests faces_down, headed, mute_dir, pointer, reject_time_dir,
turns, walker); every game with key bindings (dungeon, gems, pusher, and
the tests arcade, corridor, duo, game, headed, paced, turns); the stock
meters that are really state (lives and stones in gems, lives and bolts in
the dungeon, lives and blocks in pusher); `input_key/2` (arcade). The
viewer and the training environment change little: key events still
arrive on channels, and the agent still presses keys.

## Work, in order

1. Spec text for the three changes (§2, §3, §H), and this file's
   decisions settled.
2. Compiler: `r/6` and direction-indexed tables; the two basis functions;
   rejection of `measure/2` and meter reads in reactions (as now) and of
   `dir/3`.
3. Runtime: key and idle inputs per cursor site, latched taps, the kernel's
   evaluation of key clauses at cursor sites.
4. Migration of the models above, each checked against its present
   behaviour where the law is meant to be unchanged (the hunters' per-bond
   rates, for instance, against the `dir/3` versions).
5. Agents: the starting policy from idle rates; gems retrained.
