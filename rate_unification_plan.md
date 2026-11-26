# Everything in `r`: a server, its terminals, keys as rates

A proposal (2026-11-26, revised four times after review the same day),
before any of it is built. Networked play, which this design is meant to
allow later without changing its fundamentals, is in `web_game_plan.md`.

## The problem

A player's move and an NPC's move are the same rewrite, but the language
says them two ways: an NPC's is a reaction (`r/5`) inside the Markov
chain, its direction chosen by `dir/3` weights; a player's is a key
binding (`key/3`) calling `keypress/3`, which applies the first answer of a
`command/6` relation between slices of simulated time. So random and
controlled moves cannot be written alike, an uncontrolled player cannot be
written at all, and an agent's starting key distribution has nothing to
come from. Meters have become simulation state (gems' stones and lives),
and terminal scripts (respawns) hold state the board should hold. The game
layer has also grown a turn-based mode nobody asked for.

## Principles

- **The board is the world.** Everything that persists and interacts lives
  in cell states and evolves by reactions: a local, cellular model of a
  physical universe.
- **Terminals are nearly stateless.** A terminal is a cursor, some meters,
  and (if the game wants it) a memory of what it has seen. Its logic should
  be minimal; anything an agent would have to carry is state to avoid.
- **Reactions never see cursors or terminals.** A rule interacts with them
  only through its own cell's key and idle indicators (and sends them
  messages as side effects). A site reaction's tally counts its neighbours'
  states, not their cursors or keys.
- **No state is privileged.** A cell is a player because a terminal's
  cursor is on it. Any state is playable: by a person if it responds to
  keys, by an agent if a policy plays it (`drive/3`). A character can turn
  into another state at any time and play continues from that state.

## The model

- The **server** runs the world: the board, its reactions, the cells'
  clocks, and the world's timers. It holds no meters and runs no agents.
- **Terminals** connect to it, each with its cursor, meters, memory, and
  controls (a keyboard, the shared tool palette, a pointer). A terminal is
  driven by a person or an agent. Every terminal runs the same game
  definition.

"Server" is a role, not a machine: in local play one program is the server
and every terminal; in networked play every client replays the server's
calculations from the same certified moves (`web_game_plan.md`).

## The server

### Reactions: `r(A, B, C, D, R)` and `r(A, B, C, D, R, Dir)`

The sixth field is the direction: the rewrite of a cell holding A and its
neighbour in direction Dir, holding B, to (C, D), at rate R on that bond.
Dir may be bound by the head or the body; `r/5` acts on every bond. With
q(a, b, d; c, e) the summed rate of the distinct answers with direction d
(an `r/5` answer counting for every d), the generator is

  (𝓛f)(x) = Σ_i Σ_d Σ_(c,e) q(x_i, x_(i⊕δ_d), d; c, e) · [ f(x^(i, i⊕δ_d)_(c,e)) − f(x) ].

Clocks (`clock/2,3`) are unchanged: a clocked site attempts after its gamma
delay and fires (d, c, e) with probability μ_s q(s, x_(i⊕δ_d), d; c, e).
Site reactions (`r/3`, tallies) are allowed alongside directions.

### Rates: time basis functions with key coefficients

Inputs to a rate are the **time basis functions** (`time_basis/3`, spikes
included) and the **key indicators**:

- `key(K, G)`: G is 1 at a site holding a cursor whose terminal has key K
  **active**, 0 elsewhere.
- `idle(G)`: G is 1 at a site holding no cursor, 0 at one holding a cursor.

**A rate is linear in the time basis functions, and its coefficients are
multilinear polynomials in the key indicators**: R = c_0(κ) + Σ_b c_b(κ) G_b(t).
Chords are products (`10 * Up * Left`); `1 - G` is "not active". The
compiler checks R ≥ 0 at every corner of the indicators a rate uses
(skipping impossible corners: idle excludes keys) and bounds R by its
largest corner. A process that runs only while idle and varies in time is
`A * Idle + C * Idle * Gb`.

**When a key is active.** A key is active while it is held, or after a tap
until its latch is released:

- A cell **processes** a key when a clause using any `key/2` indicator
  fires at it. Processing releases every latch at that cell, for the
  pressed key and all others; a key still held stays active.
- A latch expires after its expiry time even if nothing processed it.
  Expiry has a default and can be set for all keys or per key:
  `key_latch(K, Ms)` (the first answer for K, so a clause with K unbound
  sets the default).

(A cooldown after processing was considered, against accidental double
taps, and left out: a quick tap is unlikely to cause one, and it would
complicate the rates.)

The rule holds for every reaction: pair reactions (`r/5`, `r/6`) and site
reactions (`r(A, C, Rate)`, with tallies), including coefficients of a spike
basis (a key-gated synchronous rule acts only where the key is active).

Indicators change only at ticks, so they are piecewise constant and a rate
reading them is sampled exactly by thinning. A held key makes the cell
respond at a finite rate (exponential waits), or at its clock. Key clauses can fire only at cursor sites and are evaluated
there alone; idle clauses sit in the ordinary tables, rejected at cursor
sites.

### Side effects: messages to terminals

A proof's side effects are messages to terminals, never server state:

- `gain(M, N)`: N added to meter M of the terminal whose cursor is at A;
  nothing if none.
- `all_gain(M, N)`: N added to meter M of every terminal.
- `swap`: a cursor at A moves to B and one at B moves to A.
- `remove(source)`, `remove(target)`: the cursor at A, or at B, is removed
  and its terminal told. "A eats B" is `remove(target), swap`.

There is no gain to the target's terminal: a meter that the board could
both feed and be fed by would be hidden simulation state.

### World timers

`begin/0` builds the board; `happen(Shape, world(Name), Rate)` timers edit
it (read, write, count, world-wide messages, ending the world). World
timers never create terminals or place cursors.

## The terminals

### Meters

Meters are scores (there may be several, such as gems rescued and
civilians injured, combined differently into different agents' rewards)
and supplies (which ration a terminal's tool use). A terminal script may
read its meters, for instance to replenish a supply faster above a score,
but games should avoid this: whatever terminal logic reads becomes state an
agent must be given. Meters are read only with a terminal id,
`measure(T, M, V)`, so reaction bodies cannot read them.

An agent is shown the meters some terminal script reads, its memory if the
game declares one, and the count meters on the display (they describe the
board). Meters that are only written (scores) are not shown to it; rewards
come from them. Its own key history is not shown.

### Characters, spawning, agents, death

A game offers characters, each a starting state, with places to spawn:

```prolog
character(explorer, player(3, 3)).
spawn(explorer, X, Y) :- member(X-Y, [2-2, 3-2, 2-3, 3-3]).   % in order of preference
agents(stalker, 2).                                           % agents wanted, per character
```

To spawn, a terminal sends the character and its candidate cells (computed
from its view of the board). Placing a cursor and writing the cell under it
are one atomic act: the world places the cursor on the first candidate
holding no cursor (and satisfying the request's condition, if any) and
writes the character's state there, or does neither. If no candidate
works, the terminal has no cursor and may try again. Spawning is its own
permission, apart from writing cells, so a visitor who cannot write cells
can still spawn.

Who spawns:

1. **Terminal timers** may spawn automatically (a respawn). Allowed, but
   discouraged: permadeath is the favoured design. An agent driving that
   terminal benefits, but does not cause it.
2. **People** choose a character from a menu when they connect a terminal,
   and again when their cursor is removed while they stay connected.
3. **Agent assignment:** whoever runs the world (locally, or a client in
   simultaneous networked play) may create a pseudoterminal for an agent
   and spawn it, within the budget (`agents/2`). This is the assigner's
   act, not any terminal's or agent's.
4. **The trainer** takes the person's place: it chooses a character and
   spawns it.
5. **Attract mode** does the same locally.

In 4 and 5 the choice is among characters whose starting state a policy
plays (`drive/3`), so every character with an actor-critic is trained
without the designer saying how the trainer should choose.

Death is the removal of a terminal's cursor, and it is final for that
character: there is no respawn and no lives meter. Lives, if a game wants
them, are simulation state: a caught player is disabled for a while and
recovers where it stands, losing a life in its state, and with none left
its cursor is removed and its remains stay on the board. A person whose
cursor is removed goes back to choosing a character; an agent's episode
ends there, and its assigner decides whether to assign another.

A terminal that is still connected keeps viewing after its cursor is
removed (its character died there). A terminal that disconnects, or is
disconnected after staying silent (the terminal warns first), loses its
cursor too; its character's cell is then idle and, if the state has idle
clauses, goes on as an uncontrolled drifter.

`remove_cursor_if_unresponsive` is sugar for a terminal timer that removes
the cursor when it stands on a state with no key-responding clause, unless
`may_be_unresponsive(S)` says that state is expected to recover (a
stunned player). It is ordinary terminal logic, written out by the
compiler.

### Terminal timers

`happen(Shape, terminal(Name), Rate)`: one copy per terminal, run by the
terminal itself (wins, losses, replenishing supplies). A terminal timer is
in effect an automated use of the primitives a person uses. `finish/1`
in a terminal timer ends that terminal's session (and its agent's
episode); in a world timer it ends the world for everyone, and only an
owner or maintainer can restart it.

### What a terminal may ask of the world

- read cells and count cells matching a pattern (always);
- write cells and spray tools along a line from (X1, Y1) to (X2, Y2) over a
  time, within its role's permissions;
- spawn (above), remove its cursor, read its position (after removal its
  last position, flagged), and test for a cursor at a cell;
- pause (by role) and resume (the terminal that paused, or a higher role);
- send changes to its key state (not repeated states).

Any request may carry a condition on the cell it concerns (a predicate the
cell's state must satisfy, as the terminal believes it does), like a
conditional update in a database. The world applies the request only if
the condition holds when it is applied. Conditions are defence in depth
against a game that does not say what should happen.

### View, sight and memory

`view/2`, `sight/2` and `remember/1` are per character: they take the
state under the cursor (`view(player(_, _), 7)`). A terminal without a
cursor sees the whole board if the world allows spectators to
(`spectators(whole_board)`, the default) or nothing (`spectators(none)`),
or, after its cursor's removal, the view around its last position.

## Display

- `color/2` is the cell's background.
- `icon(State, Src, Options)`: every clause whose pattern matches the cell
  is drawn, in the order matched, so a cell can carry several icons (the
  player, then what it holds). Options: `color(C)` (always the icon's
  colour, overriding the icon file's), `scale(S)`, `at(DX, DY)` (offset in
  cells), `turn(Deg)`, `face(Dir)`. All may depend on the state through
  the clause body. `rotate/2,3` goes.
- `show/4` for meters.

The agents' atlas draws the same commands, so agents see the same icons.

## Order

In local play, terminals run their scripts each tick in the order they were
created, so a replay is deterministic (apart from GPU reductions in agents'
networks, which change only which moves an agent makes).

## What goes away

`key/3` (every binding in the bundled models applied a command),
`keypress/3`, `command/6` as a convention, the key guards, `dir/3`,
`faces/2`, `input/2`, `input_key/2`, `move/1`, `rotate/2,3`, `playing/1`,
stock meters as simulation state, lives as meters and respawn scripts, and
`turns/1` with everything that supports it (the clocked-state tables, the
turn-taking runtime, the dungeon's turn-based play, `models/test/turns.pl`).

## Built-ins

| | |
|---|---|
| reaction bodies, new | `r/6`, `key/2`, `idle/1`, `swap/0`, `remove/1` (`source`, `target`), `all_gain/2` |
| reaction bodies, changed | `gain/2` goes to the terminal at A |
| terminal scripts, new | `self/1`, `removed/1`, `cursor_at/3`, `spray/6` |
| terminal scripts, changed | `measure/3`, `gain/3`, `locate/3` (terminal id first) |
| declarations, new | `character/2`, `spawn/3`, `agents/2`, `key_latch/2`, `spectators/1`, `remove_cursor_if_unresponsive/0`, `may_be_unresponsive/1` |
| declarations, changed | `icon/3` (options), `happen/3` (`world(N)`, `terminal(N)`), `reward/2` (policy, meter), `view/2`, `sight/2`, `remember/1` (per state) |
| removed | `key/3`, `keypress/3`, `dir/3`, `faces/2`, `input/2`, `input_key/2`, `move/1`, `rotate/2,3`, `playing/1`, `turns/1` |

## Gems, rewritten

```prolog
cell(rock). cell(floor). cell(gem). cell(stone). cell(remains).
cell(player(S, L)) :- between(0, 3, S), between(1, 3, L).   % stones in hand, lives
cell(stunned(S, L)) :- between(0, 3, S), between(1, 2, L).
cell(h(D)) :- direction(D).

r(h(D), floor, floor, h(D), 2, D).                            % hunters crawl ahead,
r(h(D), X, h(E), X, 1.2, D) :- cell(X), direction(E), E \== D.   % turn,
r(h(D), player(S, L), h(D), stunned(S, L1), 16, D) :- L > 1, L1 is L - 1.   % and catch
r(h(D), player(_, 1), h(D), remains, 16, D) :- remove(target).
r(stunned(S, L), X, player(S, L), X, 0.125) :- cell(X).      % back up in two seconds or so
r(stone, X, floor, X, 0.025) :- cell(X).                      % stones crumble

step(player(S, L), floor, floor, player(S, L)) :- swap.
step(player(S, L), gem, floor, player(S, L)) :- swap, gain(gems, 1).
drop(player(S, L), floor, player(S1, L), stone) :- S > 0, S1 is S - 1.
r(A, B, C, D, R, Dir) :- step(A, B, C, D), direction(Dir),
    ( key_dir(K, Dir), key(K, G), R = 10 * G ; idle(G), R = 0.5 * G ).
r(A, B, C, D, R, Dir) :- drop(A, B, C, D), direction(Dir),
    ( drop_key(K, Dir), key(K, G), R = 10 * G ; idle(G), R = 0.01 * G ).
r(player(S, L), X, player(S1, L), X, 0.0625) :- cell(X), S < 3, S1 is S + 1.

icon(player(_, _), 'delapouite/person', [color('#5fd3e8')]).
icon(player(S, _), 'lorc/stone-block', [color('#c9b99a'), scale(0.35), at(0.3, 0.3)]) :- S > 0.
icon(stunned(_, _), 'lorc/dread-skull', [color('#ff8080')]).
icon(h(D), 'lorc/ghost', [color('#e07ae6'), face(D)]).
view(player(_, _), 7). view(stunned(_, _), 7).

character(explorer, player(3, 3)).
spawn(explorer, X, Y) :- member(X-Y, [2-2, 3-2, 2-3, 3-3]).
meter(gems, stock(0, 0, 999)).                                % a score
meter(left, count(gem)).
remove_cursor_if_unresponsive.
may_be_unresponsive(stunned(_, _)).
happen(inf, world(won), 20) :- count_type(gem, 0), finish('Every gem collected').
drive(gem_seeker, player(_, _), []).
reward(gem_seeker, gems).
```

There are no terminal timers: lives and recovery are on the board.

## Migration

Rewritten, their trained agents discarded: every model with `dir/3` or
`faces/2` (dungeon, gems, pusher, runtumble, sand; tests faces_down,
headed, mute_dir, pointer, reject_time_dir, walker), every game with key
bindings (dungeon, gems, pusher; tests arcade, corridor, duo, game, headed,
paced), the stock meters and respawn scripts (gems, dungeon, pusher),
`input_key/2` (arcade). Deleted: `turns/1` and `models/test/turns.pl`;
the dungeon becomes real-time.

## Work, in order

1. Spec: §2 (`r/6`, `key/2`, `idle/1`, the coefficient rule, active keys),
   §3 (the generator with q(·, ·, d; ·, ·)), §H rewritten around world and
   terminals, characters, the display.
2. Delete `turns/1` and its support.
3. Determinism fixes that matter already (`web_game_plan.md`, "What the
   runtime must guarantee now"): the game layer's random waits without
   `Math.log`; fixed slicing; a complete move log.
4. Compiler: `r/6`, direction-indexed tables; key coefficients with the
   corner check; side effects as terminal messages; terminal and world
   timers; characters, spawning, the sugar; `icon/3` with options;
   rejection of everything removed.
5. Runtime: terminals (cursor, meters, keys with latches,
   timers, memory), key clauses at cursor sites, cursor exclusivity,
   conditional requests, the line spray, characters and the agent budget.
6. Models migrated; the corridor and gems retrained; agents start from the
   idle rates.

## Status (2026-11-26)

Done: 1 to 4; 5 except `spray/6` and the networked requests; 6 except
gems' retraining and agents' starting policy from the idle rates. Removed
along the way: deferred reactions (a reaction whose body ran script goals
when it fired, which let a reaction read the game) and `input/2`. Rates
that read indicators keep a module to the uniformized kernel, so gems,
pusher and dungeon now run there.
