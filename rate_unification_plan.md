# Everything in `r`: a server, its terminals, keys as rates

A proposal (2026-11-26, revised twice after review the same day), before
any of it is built. Networked play, which this design is meant to allow
later without changing its fundamentals, is in `web_game_plan.md`.

## The problem

A player's move and an NPC's move are the same rewrite, but the language
says them two ways: an NPC's is a reaction (`r/5`) inside the Markov
chain, its direction chosen by `dir/3` weights; a player's is a key
binding (`key/3`) calling `keypress/3`, which applies the first answer of a
`command/6` relation between slices of simulated time. So random and
controlled moves cannot be written alike, an uncontrolled player cannot be
written at all, and an agent's starting key distribution has nothing to
come from. Meters have become simulation state (gems' stones and lives).
And the game layer has grown a turn-based mode nobody asked for.

## The model

- The **server** runs the world: the board, its reactions, the cells'
  clocks, and the world's timers. It holds no meters and runs no agents.
- **Terminals** connect to it. Each has a small state (its cursor; its
  meters; what it remembers seeing) and controls (a keyboard, the shared
  tool palette, a pointer). A terminal is driven by a person or an agent.
  Every terminal runs the same game definition, for itself.
- No cell state is privileged. A cell is a player because a terminal's
  cursor is on it; its state decides what the keys do. NPCs and players of
  the same kind are the same clauses.

"Server" is a role, not a machine: in local play one program is the server
and every terminal; in networked play every client replays the server's
calculations from the same certified inputs (`web_game_plan.md`).

## The server

### Reactions: `r(A, B, C, D, R)` and `r(A, B, C, D, R, Dir)`

The sixth field is the direction: the rewrite of a cell holding A and its
neighbour in direction Dir, holding B, to (C, D), at rate R on that bond.
Dir may be bound by the head or the body; `r/5` acts on every bond. With
q(a, b, d; c, e) the summed rate of the distinct answers with direction d
(an `r/5` answer counting for every d), the generator is

  (𝓛f)(x) = Σ_i Σ_d Σ_(c,e) q(x_i, x_(i⊕δ_d), d; c, e) · [ f(x^(i, i⊕δ_d)_(c,e)) − f(x) ].

Clocks (`clock/2,3`) are unchanged: a clocked site attempts after its
gamma delay and fires (d, c, e) with probability μ_s q(s, x_(i⊕δ_d), d; c, e)
(the present rule, with the direction draw folded into q). Site reactions
(`r/3`, tallies) are allowed alongside directions.

### Rates: time basis functions with key coefficients

Inputs to a rate are the **time basis functions** (`time_basis/3`, as now,
spikes included) and the **key indicators**, functions of the site and the
moment:

- `key(K, G)`: G is 1 at a site holding a cursor whose terminal holds key
  K, or has tapped K since the site last updated; 0 elsewhere. A site
  **updates** at an event that has it as either end, or at its clock's
  attempt if it is clocked. (A tap is latched until then.)
- `idle(G)`: G is 1 at a site holding no cursor, 0 at one holding a cursor.

**A rate is linear in the time basis functions, and its coefficients are
multilinear polynomials in the key indicators**:
R = c_0(κ) + Σ_b c_b(κ) G_b(t). Chords are products (`10 * Up * Left`);
`1 - G` is "not held"; every Boolean condition on keys is such a
polynomial. The compiler checks R ≥ 0 at every corner of the indicators a
rate uses (skipping impossible corners: idle excludes keys) and bounds R by
its largest corner. An inhomogeneous process that runs only while idle is
`A * Idle + C * Idle * Gb`.

Indicators change only at ticks, so they are piecewise constant and a rate
reading them is sampled exactly by thinning. A held key makes the cell
respond at a finite rate (exponential waits), or at its clock:
responsiveness is a property of the cell. Key clauses can fire only at
cursor sites and are evaluated there alone; idle clauses sit in the
ordinary tables, rejected at cursor sites.

### Side effects: messages to terminals

A proof's side effects are messages to terminals, never server state:

- `gain(M, N)`: N added to meter M of the terminal whose cursor is at A;
  nothing if none.
- `all_gain(M, N)`: N added to meter M of every terminal.
- `swap`: a cursor at A moves to B and one at B moves to A.
- `remove(source)`, `remove(target)`: the cursor at A, or at B, is removed
  and its terminal told. "A eats B" is `remove(target), swap`.

Cursors never share a cell: a request to place one where one is, is refused.

### World timers

`begin/0` builds the board; `happen/3` timers owned by the world edit it
(read, write, count, and world-wide messages), as now. World timers never
create or place cursors: that is a terminal's act.

## The terminals

### State, and what agents see of it

A terminal's state is its cursor (or none), its meters, and, if the game
declares `remember/1`, what it remembers seeing. **Meters are read only
with a terminal id**: `measure(T, M, V)`, where a terminal's own scripts
get their id from `self(T)`. Reaction bodies have no terminal, so they
cannot read meters; the board stays a reaction-diffusion model.

An agent is given as state only what its terminal's logic reads: the
meters some terminal script reads (a supply that rations its tools, lives
read by its respawn script), and its memory if any. Meters that are only
written (scores) are not shown to it; rewards come from them. By default an
agent's context is stateless apart from its terminal id, which ties it to
its cell.

### What a terminal may ask of the server

- read and write cells; count cells matching a pattern;
- place its own cursor (refused on an occupied cell), remove it, read its
  position (after removal its last position, flagged as removed), and
  test for a cursor at a cell (giving that cursor's terminal id, for
  messaging later);
- pause and resume (only the terminal that paused may resume);
- spray a tool along a line from (X1, Y1) to (X2, Y2) over time T, or
  implement a tool with reads and writes;
- send its key state.

### What a terminal does for itself

- **Meters**, scores and supplies; a supply limits its own spraying.
- **Timers** (`happen/3` owned by the terminal), one copy per terminal:
  respawns, wins and losses, which check meters, counts and whether the
  cursor is placed. A terminal timer is in effect an automated use of the
  same primitives a person uses.
- **Presentation:** messages; later, for instance, a colour filter over the
  board as a function of the time basis functions.

Death is the removal of a terminal's cursor. A respawn is a terminal
script: show a message, take a life, place the cursor on a free cell, then
write the player's state there (place first, so that no other terminal can
take the new player).

### Characters and the agent budget

A game offers characters to play, each with a spawn script, and says how
many agents it wants:

```prolog
character(explorer, ( place(2, 2), write(2, 2, player(3)) )).
agents(explorer, 0).          % agents of each character: up to this many
agents(stalker, 2).
```

In local play the person picks a character (or watches), and the trainer
or the viewer runs up to the budgeted number of agent terminals of each
character. In networked play the budget is the most agents any one client
should offer to run (a client may offer fewer, for instance without a
GPU). An agent's policy is still chosen by the state under its cursor
(`drive/3`).

### Order

In local play, terminals run their scripts each tick in the order they
were created, so a replay is deterministic (apart from the GPU's
reductions in agents' networks). In networked play each client runs its
own terminal's scripts; their effects reach the others as certified moves.

## Display

- `color/2` is the cell's background.
- `icon(State, Src, Options)`: every clause whose pattern matches the cell
  is drawn, in the order matched, so a cell can carry several icons (the
  player, then what it holds). Options: `color(C)` (always the icon's
  colour, overriding the icon file's), `scale(S)`, `at(DX, DY)` (offset in
  cells), `turn(Deg)`, `face(Dir)` (turned toward a direction). All may
  depend on the state through the clause body. `rotate/2,3` goes.
- `view/2`, `sight/2`, `transparent/1`, `remember/1`, `show/4`: per
  terminal (see "Names" below).

The agents' atlas draws the same commands, so agents see the same icons.

## What goes away

`key/3` (every binding in the bundled models applied a command),
`keypress/3`, `command/6` as a convention, the key guards, `dir/3`,
`faces/2`, `input/2`, `input_key/2`, `move/1`, `rotate/2,3`, `playing/1`,
stock meters as simulation state, and `turns/1` with everything that
supports it (the clocked-state tables, the turn-taking runtime, the
dungeon's turn-based play, `models/test/turns.pl`).

## Gems, rewritten

```prolog
cell(rock). cell(floor). cell(gem). cell(stone). cell(hurt).
cell(player(S)) :- between(0, 3, S).                  % stones in hand
cell(h(D)) :- direction(D).

r(h(D), floor, floor, h(D), 2, D).                    % hunters crawl ahead,
r(h(D), X, h(E), X, 1.2, D) :- cell(X), direction(E), E \== D.   % turn,
r(h(D), player(_), h(D), hurt, 16, D) :- remove(target).         % and catch
r(stone, X, floor, X, 0.025) :- cell(X).              % stones crumble
r(hurt, X, floor, X, 0.25) :- cell(X).                % so does the skull

step(player(S), floor, floor, player(S)) :- swap.
step(player(S), gem, floor, player(S)) :- swap, gain(gems, 1).
drop(player(S), floor, player(S1), stone) :- S > 0, S1 is S - 1.
r(A, B, C, D, R, Dir) :- step(A, B, C, D), direction(Dir),
    ( key_dir(K, Dir), key(K, G), R = 10 * G ; idle(G), R = 0.5 * G ).
r(A, B, C, D, R, Dir) :- drop(A, B, C, D), direction(Dir),
    ( drop_key(K, Dir), key(K, G), R = 10 * G ; idle(G), R = 0.01 * G ).
r(player(S), X, player(S1), X, 0.0625) :- cell(X), S < 3, S1 is S + 1.

icon(player(_), 'delapouite/person', [color('#5fd3e8')]).
icon(player(S), 'lorc/stone-block', [color('#c9b99a'), scale(0.35), at(0.3, 0.3)]) :- S > 0.
icon(h(D), 'lorc/ghost', [color('#e07ae6'), face(D)]).

character(explorer, ( place(2, 2), write(2, 2, player(3)) )).
meter(gems, stock(0, 0, 999)).                        % a score: written only
meter(lives, stock(3, 0, 3)).                         % read by respawn: agents see it
happen(inf, terminal, 20) :- self(T), removed(T), measure(T, lives, L), L > 1,
    gain(T, lives, -1), say('Caught!'), place(T, 2, 2), write(2, 2, player(3)).
happen(inf, terminal, 20) :- self(T), removed(T), measure(T, lives, L), L =< 1,
    finish('The hunters caught you').
happen(inf, world, 20) :- count_type(gem, 0), finish('Every gem collected').
drive(gem_seeker, player(_), []).
reward(gem_seeker, gems).
```

## Migration

Rewritten, their trained agents discarded: every model with `dir/3` or
`faces/2` (dungeon, gems, pusher, runtumble, sand; tests faces_down,
headed, mute_dir, pointer, reject_time_dir, walker), every game with key
bindings (dungeon, gems, pusher; tests arcade, corridor, duo, game, headed,
paced), the stock meters that are state (gems, dungeon, pusher),
`input_key/2` (arcade). Deleted: `turns/1` and `models/test/turns.pl`;
the dungeon becomes real-time.

## Work, in order

1. Spec: §2 (`r/6`, `key/2`, `idle/1`, the coefficient rule), §3 (the
   generator with q(·, ·, d; ·, ·)), §H rewritten around server and
   terminals, characters, the display.
2. Delete `turns/1` and its support.
3. Compiler: `r/6`, direction-indexed tables; key coefficients with the
   corner check; side effects as terminal messages; terminal scripts and
   world timers; `icon/3` with options; rejection of everything removed.
4. Runtime: terminals (cursor, meters, keyboard, timers, memory), the latch,
   key clauses at cursor sites, cursor exclusivity, the line spray,
   characters and the agent budget.
5. Models migrated; the corridor and gems retrained; agents start from the
   idle rates.
