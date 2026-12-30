# The game layer

Boards that people and agents play: keys, characters, scripts, sight and light.
Pipeline, the largest game, has [its own page](pipeline.md).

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

## Keys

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

## Side effects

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

## Characters and terminals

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

## Scripts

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

## Routes and tap to go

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

## The script interpreter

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

## Gems, icons and views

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

## Learned agents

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
Until the first validation it replays the first 300 decisions of a held-out
episode, played before the first update and after each one, and the status
line follows the update under way (`PPO.onProgress`).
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

## Generated levels, snake and dungeon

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

## Light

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

## Descriptions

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
