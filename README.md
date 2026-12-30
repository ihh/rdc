# rdc

**rdc** is a small language for reaction–diffusion cellular automata, and a
compiler that turns models written in it into WebAssembly.

You list the states a cell can be in and the reactions between neighbouring
cells, each with a rate. The compiler, written in Prolog, produces a
self-contained module that simulates exactly the continuous-time random process
those rates define. The same language covers ecologies, sandpiles, forest fires,
Conway's Life, polymers and playable games, and models can be compiled, edited
and painted on in the browser.

**[Try it in the browser →](https://ihh.github.io/rdc/)**

| | | | |
|:-:|:-:|:-:|:-:|
| [![Foxes and rabbits on grass](docs/img/foodweb.png)](https://ihh.github.io/rdc/viewer/?model=foodweb_chain) | [![The identity element of the sandpile group](docs/img/sandpile-identity.png)](https://ihh.github.io/rdc/viewer/?model=sandpile) | [![A fire running through forest](docs/img/fire.png)](https://ihh.github.io/rdc/viewer/?model=fire) | [![Conway's Life](docs/img/life.png)](https://ihh.github.io/rdc/viewer/?model=life) |
| Lotka–Volterra | Abelian sandpile | Forest fire | Life |

- [A first model](#a-first-model)
- [Worked examples](#worked-examples): [Lotka–Volterra](#lotkavolterra),
  [sandpiles](#the-abelian-sandpile), [forest fires](#forest-fires),
  [Life](#conways-life), [polymers](#polymers), [Snake](#snake), [others](#more-models)
- [The front end](#the-front-end)
- [Pipeline](#pipeline-work-in-progress) (work in progress)
- [Running it yourself](#running-it-yourself)
- [Documentation](#documentation)

## A first model

Rock–paper–scissors, from [`models/rps.pl`](models/rps.pl). Three species breed
into empty space, wander, and each eats one of the others:

```prolog
cell(empty).
cell(S) :- living(S).
living(red). living(green). living(blue).
eats(red, green). eats(green, blue). eats(blue, red).

A + empty => A + A @ 0.35 :- living(A).          % birth
A + empty => empty + A @ 1.0 :- living(A).       % diffusion
A + B => A + A @ 1.0 :- eats(A, B).              % predation
```

[Watch it run](https://ihh.github.io/rdc/viewer/?model=rps). There are three
things to know:

- **`cell/1` lists the legal states.** A state is any Prolog term, so it can have
  parts: `c(grass, rabbit)` is a rabbit standing on grass.
- **`A + B => C + D @ Rate` is a reaction.** Two neighbouring cells in states A
  and B become C and D together, at random, `Rate` times per unit of time on
  average. A capitalised name is a variable, and everything after `:-` is a
  condition written in ordinary Prolog, so one line can stand for a whole family
  of reactions.
- **`A => C @ Rate` is a reaction of one cell on its own.**

Rates belong to a neighbouring pair, taken in order. On the square lattice a cell
has four neighbours, so a rule that ignores its neighbour happens to a cell at
four times its rate. A one-cell reaction happens at the rate written.

The rest of the vocabulary appears in the examples below:

| You write | It means |
|---|---|
| `world(moore).` | the lattice: `vn` (4 neighbours, the default), `moore` (8), `hex` (6), `side` (4, with gravity), `compass` |
| `dir(D)` | in a condition: only toward the neighbour in direction D |
| `tally(Pattern, N)` | in a one-cell reaction: N neighbours match Pattern |
| `clock(State, Shape, Mean)` | a cell waits a regular delay after entering State, before it acts |
| `time_basis(Name, T, ...)` | a function of time that rates may follow, such as a day–night cycle |
| `color(State, '#rrggbb')`, `init(State, Weight)` | how it looks, and how it starts |

## Worked examples

Each listing is taken from the file it links to, with `...` where lines are
left out.

### Lotka–Volterra

Foxes eat rabbits, rabbits eat grass, and grass grows back. The rules for any
such food chain are written once, in
[`models/foodweb/foodweb_rules.pl`](models/foodweb/foodweb_rules.pl). A cell is
`c(Plant, Animal)`, so animals walk over plants:

```prolog
c(P, X) + c(bare, Y) => c(P, X) + c(P, Y) @ R :- spreads(P, R).
...
c(P, H) + c(Q, none) => c(bare, H) + c(Q, H) @ R :- grazes(H, P, R), ground_cover(Q).
c(P, X) + c(Q, Y) => c(P, X) + c(Q, X) @ R :- eats(X, Y, R), ground_cover(P), ground_cover(Q).
c(P, X) + B => c(P, none) + B @ R :- dies(X, R).
c(P, X) + c(Q, none) => c(P, none) + c(Q, X) @ R :- moves(X, R), ground_cover(P), ground_cover(Q).
```

As in lattice Lotka–Volterra models, eating is reproducing: when a fox
eats a rabbit, another fox takes its place. A particular ecology is then a
table of who does what, and how fast, in
[`models/foodweb/chain_core.pl`](models/foodweb/chain_core.pl):

```prolog
spreads(grass, 0.25).
wilts(grass, 0.01).
grazes(rabbit, grass, 0.3).
eats(fox, rabbit, 0.3).
dies(rabbit, 0.05).
dies(fox, 0.03).
```

[Watch it run](https://ihh.github.io/rdc/viewer/?model=foodweb_chain): rabbits
bloom in patches and foxes follow them.
[`models/foodweb/web.pl`](models/foodweb/web.pl) is a six-species web made the
same way, and `make foodweb` compares both with their mean-field equations.

### The Abelian sandpile

In the model of Bak, Tang and Wiesenfeld, grains fall slowly on random cells. A
cell holding four topples, giving one to each neighbour, which may topple in
turn: an avalanche.

A toppling changes five cells, and a reaction changes two. So
[`models/sandpile.pl`](models/sandpile.pl) takes it in steps. In
`c(Height, Owed)`, `Owed` counts the grains a toppling cell has still to hand
over:

```prolog
% slow driving: a grain falls on a cell at rest
c(H, 0) => c(H1, 0) @ 0.0001 :- H < 4, H1 is H + 1.
% a cell with four or more grains topples: it sets four aside...
c(H, 0) => c(H1, 4) @ 1000 :- H >= 4, H1 is H - 4.
% ...and hands them over, one in each direction, to a neighbour or a sink
c(H, Owed) + c(J, O) => c(H, D) + c(J1, O) @ 1000 :-
    dir(D), Owed is D + 1, J < 15, J1 is J + 1.
c(H, Owed) + sink => c(H, D) + sink @ 1000 :- dir(D), Owed is D + 1.
```

This gives the right answer because the sandpile is Abelian: the order in which
grains are handed over does not change where they end up.
[`tests/test_sandpile.mjs`](tests/test_sandpile.mjs) checks the settled pile cell
by cell against a direct implementation, and the proportions of cells at each
height against the exact values. The square picture at the top is the identity
element of the sandpile group on a 100 × 100 board, computed with this model.

[Watch it run](https://ihh.github.io/rdc/viewer/?model=sandpile). Avalanches
flash orange. Grains leave only at sinks, the scattered black cells.

### Forest fires

[`models/bench/fire.pl`](models/bench/fire.pl) has forest, grass, burning cells
and ash, with published rates for savanna and forest, per year:

```prolog
per_cell(g, f, 2.0e-4).        % recruitment
...
per_cell(b, a, 1.0e6).         % burn-out
per_cell(a, g, 5.0).           % regrowth
per_cell(g, b, 1.0e-4).        % ignition
X + Y => Z + Y @ R :- cell(Y), per_cell(X, Z, V), R is V / 4.
...
b + g => b + b @ 9.0e6.          % fire spreads into grass
b + f => b + b @ 1.11e5.         % and into forest
```

A tree takes thousands of years to arrive and seconds to burn, so the rates span
ten orders of magnitude. Nothing in the model deals with that. The compiled
module contains several exact simulation methods, and it switches between them as
the board changes: one that is cheap when little happens, another while a fire is
burning. [Watch it run](https://ihh.github.io/rdc/viewer/?model=fire), and paint
some burning cells to start a fire.

### Conway's Life

The rules of Life need only a count of live neighbours. What is unusual about
Life, among models like these, is that every cell acts at the same moment.
[`models/test/life_sync.pl`](models/test/life_sync.pl) gets that from a function
of time, a spike once per generation. An infinite rate during a spike is a
certain move:

```prolog
world(moore).
cell(dead). cell(alive).
time_basis(generation, _, spike(1)).
dead => alive @ R :- tally(alive, 3), basis(generation, G), R = inf * G.
alive => dead @ R :- tally(alive, N), ( N < 2 ; N > 3 ), basis(generation, G), R = inf * G.
```

[Watch it run](https://ihh.github.io/rdc/viewer/?model=life). A finite number in
place of `inf` gives a probabilistic Life. Plain rates and no spike give
asynchronous Life, [`models/test/life.pl`](models/test/life.pl), where cells act
one at a time.

### Polymers

A cell can hold a pointer to its neighbour, and two cells that point at each other
are bonded. In
[`models/sandbox/polymers.pl`](models/sandbox/polymers.pl) a monomer is
`poly(Kind, In, Out)`, with a port toward the monomer before it in the chain and
one toward the monomer after:

```prolog
bond_dir(poly_b, poly(_, I, _), I, in).
bond_dir(poly_b, poly(_, _, O), O, out).

% drift, carrying both bonds
poly(K, _, _) + empty => empty + poly(K, _, _) @ 1.0 :- carry(home:poly_b, neighbor:poly_b).
% a bond forms between facing free ports, and breaks
poly(K1, I1, null) + poly(K2, null, O2) => poly(K1, I1, D) + poly(K2, E, O2) @ 0.05 :- dir(D), is_opposite(E, D), poly_apart(I1, D), poly_apart(E, O2).
poly(K1, I1, D) + poly(K2, E, O2) => poly(K1, I1, null) + poly(K2, null, O2) @ 0.01 :- dir(D), is_opposite(E, D).
```

`bond_dir` declares the ports to be the two ends of a bond, and `carry` takes the
bonds along when a monomer moves: its partners' pointers turn to follow it. A move
that would leave a partner out of reach cannot happen, so chains wander and fold
without breaking. Free monomers join into chains and rings.

[Watch it run in the sandbox](https://ihh.github.io/rdc/viewer/sandbox.html#modules=polymers).
The same bonds make self-avoiding membranes, RNA that folds and is copied, and
working logic circuits.

### Snake

A game is a model in which some rates depend on the keyboard. `key(K, G)` gives
G = 1 where the player is and key K is the latest one held, and 0 otherwise, so a
rate multiplied by G happens only on that key.

The snake in [`models/games/snake.pl`](models/games/snake.pl) is a chain of cells,
each pointing at the next, and no rule ever sees more than two of them:

```prolog
step(empty, D, body(D, plain), head(D)) :- swap.
step(apple, D, body(D, fed), head(D)) :- swap, gain(apples, 1).
step(X, _, dead, X) :- blocks(X), remove(source).
...
% a side arrow: turn and step that way
head(H) + X => C + Y @ R :- dir(D), side(H, D), key_dir(K, D), step(X, D, C, Y), beat_rate(P), key(K, G), R = P * G.
...
tail(D, 0) + body(E, Meal) => empty + tail(E, N) @ P :- dir(D), beat_rate(P), meals(Meal, N).
```

The head steps into the next cell, leaving a piece of body that points after it,
and `swap` takes the player along. `gain` scores an apple; `remove` ends the
game. The tail pulls in separately, one cell a beat. Head and tail keep time
because both run on regular clocks, not because either knows about the other:

```prolog
clock(head(_), 1000, M) :- pace(P), M is 1 / P.
clock(tail(_, _), 1000, M) :- pace(P), M is 1 / P.
```

The rest is ordinary Prolog around the board: what to build at the start, who can
play, what to show, and when the game is over.

```prolog
begin :- forall(( between(0, 19, X), between(0, 19, Y), edge(X, Y) ), write(X, Y, wall)).
...
character(snake, egg).
spawn(snake, 9, 10).
...
happen(inf, terminal(lost), 20) :- self(T), removed(T), finish('The snake ran into something').
```

[Play it](https://ihh.github.io/rdc/viewer/?model=snake). The arrow keys steer,
and the first one hatches the egg.

### More models

| | |
|---|---|
| [Falling sand](https://ihh.github.io/rdc/viewer/?model=sand) | gravity, in a world with an up and a down: [`models/sand.pl`](models/sand.pl) |
| [Excitable medium](https://ihh.github.io/rdc/viewer/?model=excitable) | travelling waves from cells with regular clocks: [`models/excitable.pl`](models/excitable.pl) |
| [Run-and-tumble swimmers](https://ihh.github.io/rdc/viewer/?model=runtumble_hex) | particles that crowd together because they persist: [`models/runtumble.pl`](models/runtumble.pl) |
| [Circuits](https://ihh.github.io/rdc/viewer/?model=circuits) | gates, a latch, an oscillator and perceptrons, built from polymers: [`models/circuits/circuits.pl`](models/circuits/circuits.pl) |
| [Sokoban](https://ihh.github.io/rdc/viewer/?model=sokoban), [Keys](https://ihh.github.io/rdc/viewer/?model=keys) | games that generate their own levels: [`models/games/sokoban.pl`](models/games/sokoban.pl), [`models/games/keys.pl`](models/games/keys.pl) |
| Ising ferromagnet | Glauber dynamics from `tally/2`: [`models/test/ising_core.pl`](models/test/ising_core.pl) |
| RNA folding | [`models/test/rna.pl`](models/test/rna.pl), and copying a strand, [`models/test/replicate.pl`](models/test/replicate.pl) |
| A cavern civilization | geology, farming, tribes and building: [`models/world/world.pl`](models/world/world.pl) |

## The front end

Everything runs in the browser, with nothing to install, from
**<https://ihh.github.io/rdc/>**.

| Page | Use it to |
|---|---|
| [Sandbox](https://ihh.github.io/rdc/viewer/sandbox.html) | mix rule modules (polymers, photons, hunters, liquids, membranes…) into a world of your own, paint in it and walk around it |
| [Viewer](https://ihh.github.io/rdc/viewer/) | run any bundled model or game, look inside it, and edit its rules |
| [Trainer](https://ihh.github.io/rdc/viewer/train.html) | train a reinforcement-learning agent on a game, and watch it improve |

![The viewer, running the food chain](docs/img/viewer.png)

**Painting.** In the viewer, pick a state under *Brush* and drag on the board.
*Spray* scatters cells for as long as you hold, *Radius* sets the size, and
shift-click picks up the state under the pointer. Hover over a cell to read its
state. In the sandbox the brushes are in the strip at the side, and the first tool,
*Move*, paints nothing.

**Running.** Speed is in sweeps, or in units of the model's own time. *Reset*
starts again, from the model's own mix or others.

**Playing.** The arrow keys or the on-screen pad move you; Escape opens the
status screen, where you choose a character. *Save replay* writes a game to a file.

**Editing.** Open *Edit model source* under the board, change a rule or a rate, and
press *Compile and run* (Ctrl- or Cmd-Enter). The compiler itself runs in the
browser. If the states are unchanged, the board carries on under the new rules. The
`?-` line below takes queries, such as `r(red, X, C, D, R).` for everything red
can do.

**Linking.** `viewer/?model=snake` opens a model, and
`viewer/sandbox.html#modules=polymers+photons` a sandbox with those modules. The
sandbox saves your worlds in the browser.

There are more details in [docs/viewer.md](docs/viewer.md). These older demos,
which do not use the compiler, are on ianholmes.org:
[Paint the Wall](https://ianholmes.org/games/cavern/paint-the-wall.html) (a
painting game), [free paint](https://ianholmes.org/games/cavern/reaction-diffusion-full-wall.html),
the [reaction–diffusion wall](https://ianholmes.org/games/cavern/reaction-diffusion-wall.html),
[1,024 two-state walls](https://ianholmes.org/games/cavern/two-state-1024-wall.html) and
[RD Prolog Lab](https://ianholmes.org/games/cavern/rd-prolog-lab.html), where this
project started.

## Pipeline (work in progress)

> [!WARNING]
> Pipeline is unfinished. It has one hand-made level, its rules still change, and
> it is not yet connected to the trainer.

[![Pipeline](docs/img/pipeline.png)](https://ihh.github.io/rdc/viewer/?model=pipeline)

[Pipeline](https://ihh.github.io/rdc/viewer/?model=pipeline) is a reimplementation,
as a cellular automaton, of the BBC Micro game
[Pipeline](https://en.wikipedia.org/wiki/Pipeline_(video_game)): collect the gems in
a maze of rooms and pipes. Every mechanism (pipes, flames, crates, ropes, doors, a
rival snake) is a reaction between two neighbouring cells. The aim is a world rich
enough to be worth learning, and cheap enough to simulate, for training
reinforcement-learning agents.

The training side works today on a smaller game, Gems
([`models/games/gems_train.pl`](models/games/gems_train.pl)), in the
[trainer](https://ihh.github.io/rdc/viewer/train.html).
[docs/pipeline.md](docs/pipeline.md) records what has been built.

## Running it yourself

You need [SWI-Prolog](https://www.swi-prolog.org/) (tested with 9.0.4) and Node.js
(tested with 22 and 24). The compiler writes WebAssembly itself, so there is no
other toolchain.

Compile a model:

```bash
swipl rdc.pl -- models/rps.pl out/rps
```

Open one of your own in the viewer:

```bash
tools/demo.sh mymodel.pl
```

Run it from JavaScript, in Node or a page:

```js
import fs from 'node:fs';
import { instantiate, decode, randomState } from './runtime/rd_runtime.mjs';

const meta = JSON.parse(fs.readFileSync('out/rps/model.json'));
const sim = await instantiate(fs.readFileSync('out/rps/model.wasm'), meta);
sim.configure(128, 128);
sim.seed(1);
const grid = sim.grid();
for (let i = 0; i < grid.length; i++) grid[i] = randomState(meta.cell_type);
sim.runUntil(10);                                 // 10 units of time
console.log(decode(meta.cell_type, sim.grid()[0]));
```

## Documentation

- [docs/language.md](docs/language.md): the whole language
- [docs/games.md](docs/games.md): keys, characters, scripts, sight, light, and learned agents
- [docs/viewer.md](docs/viewer.md): the viewer and the sandbox
- [docs/compiler.md](docs/compiler.md): how models are compiled and simulated
- [docs/pipeline.md](docs/pipeline.md): Pipeline
- [docs/surface-crns.md](docs/surface-crns.md): importing surface CRN models
- [docs/results.md](docs/results.md): measurements and experiments, as recorded
- [docs/testing.md](docs/testing.md): what the tests check
- [spec/rdc-spec.pdf](spec/rdc-spec.pdf): the formal definition
- [CLAUDE.md](CLAUDE.md): working on this repository

Game icons are by Lorc and Delapouite, [game-icons.net](https://game-icons.net),
under [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/). The browser
compiler includes a WebAssembly build of SWI-Prolog, under
[its own license](viewer/compiler/swipl/LICENSE.txt).
