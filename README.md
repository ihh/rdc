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
  [rates that change with time](#rates-that-change-with-time),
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

[Watch it run](https://ihh.github.io/rdc/viewer/?model=rps).

**The first lines are plain Prolog.** `living(red).` is a *fact*: red is living.
`cell(S) :- living(S).` is a *rule*, where `:-` reads as "if": S is a state of a
cell if S is living. Names starting with a capital are variables, and the rest are
constants. In conditions a comma means "and", a semicolon "or", and `_`
"anything". `living` and `eats` are not part of rdc. They are this model's own
*predicates*, or named relations, and you can make up as many as you like.

**The arrows are reactions.** `A + B => C + D @ Rate` says that two neighbouring
cells in states A and B become C and D together, at random, `Rate` times per unit
of time on average. `A => C @ Rate` is a reaction of one cell on its own. A
condition may follow, after `:-`.

**Every variable stands for every value that fits.** Prolog works by finding all
the answers to a question. The last reaction asks for `eats(A, B)`, which has three
answers, so that one line is three reactions. You can put questions to a model
yourself: compile it in the viewer and type at the `?-` prompt under the editor.
`r(A, B, C, D, R)` asks for reactions:

```text
?- eats(red, X).
X = green
?- r(red, green, C, D, R).
C = empty, D = green, R = 0.37
C = red, D = red, R = 1.0
```

(The first of those two reactions comes from crowding and death, which are left
out above.)

This is the reason for building on Prolog. A lattice model is really a long table
of which pairs of states turn into which, and how fast. A few rules describe that
table, and the compiler asks Prolog for all of it before the simulation starts, so
it can refuse a model whose table is infinite or has a negative rate in it.

Unlike probabilistic Prologs such as PRISM or ProbLog, rdc keeps chance out of the
logic: the rules say what can happen and how fast, and the randomness is in when it
happens. Its nearest relatives are rule-based languages for chemistry, Kappa and
BioNetGen, and, among logic languages, CHRiSM. Section F.1 of the
[specification](spec/rdc-spec.pdf) compares them.

**Rates belong to a neighbouring pair, taken in order.** On the square lattice a
cell has four neighbours, so a rule that ignores its neighbour happens to a cell at
four times its rate. A one-cell reaction happens at the rate written.

rdc's own vocabulary is small. `cell/1` lists the legal states (the `/1` says that
it takes one argument), and the rest is explained where it is first used:

| You write | It means | First used in |
|---|---|---|
| `color(State, '#rrggbb')`, `init(State, Weight)` | how a state looks, and its share of a random start | most models |
| `dir(D)` | in a condition: only toward the neighbour in direction D | [sandpiles](#the-abelian-sandpile) |
| `time_basis(Name, T, Function)`, `basis(Name, G)` | a named function of time, and its value in a rate | [rates that change with time](#rates-that-change-with-time) |
| `world(moore)` | the lattice: `vn` (4 neighbours, the default), `moore` (8), `hex` (6), `side` (4, with gravity), `compass` | [Life](#conways-life) |
| `tally(Pattern, N)` | in a one-cell reaction: N neighbours match Pattern | [Life](#conways-life) |
| `bond_dir(...)`, `carry(...)` | bonds between cells, and moving them | [polymers](#polymers) |
| `key(K, G)`, `clock(State, Shape, Mean)` | the keyboard, and regular timing | [Snake](#snake) |

## Worked examples

Each listing is taken from the file it links to, with `...` where lines are
left out.

### Lotka–Volterra

Foxes eat rabbits, rabbits eat grass, and grass grows back. The rules for any
such food chain are written once, in
[`models/foodweb/foodweb_rules.pl`](models/foodweb/foodweb_rules.pl). A cell is
`c(Plant, Animal)`, so `c(grass, rabbit)` is a rabbit standing on grass, and
animals walk over plants:

```prolog
c(P, X) + c(bare, Y) => c(P, X) + c(P, Y) @ R :- spreads(P, R).
...
c(P, H) + c(Q, none) => c(bare, H) + c(Q, H) @ R :- grazes(H, P, R), ground_cover(Q).
c(P, X) + c(Q, Y) => c(P, X) + c(Q, X) @ R :- eats(X, Y, R), ground_cover(P), ground_cover(Q).
c(P, X) + B => c(P, none) + B @ R :- dies(X, R).
c(P, X) + c(Q, none) => c(P, none) + c(Q, X) @ R :- moves(X, R), ground_cover(P), ground_cover(Q).
```

Take the second line. It says that a cell with plant P and animal H, next to a cell
with plant Q and no animal, can lose its plant and gain a second H next door, if
`grazes(H, P, R)` has an answer. R comes from the answer too, so the rate is looked
up along with the names. As in lattice Lotka–Volterra models, eating is
reproducing: when a fox eats a rabbit, another fox takes its place.

No species is mentioned yet. A particular ecology is a table of facts saying who
does what, and how fast, in
[`models/foodweb/chain_core.pl`](models/foodweb/chain_core.pl):

```prolog
spreads(grass, 0.25).
wilts(grass, 0.01).
grazes(rabbit, grass, 0.3).
eats(fox, rabbit, 0.3).
dies(rabbit, 0.05).
dies(fox, 0.03).
```

With these facts that line is one kind of event, rabbits grazing grass at 0.3. A
new species needs new facts, and no new rules.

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

Two things are new here:

- **`H1 is H + 1` is arithmetic.** `is` works out the right-hand side and gives
  the result a name.
- **`dir(D)` says which neighbour.** Without it a reaction applies to all of them
  alike. With it, D is the direction from the first cell to the second, a number
  from 0 to 3 counting clockwise from east.

The rule uses D twice over. A cell owing four grains gives one in direction 3 and
then owes three, gives one in direction 2 and then owes two, and so on, so the
count of grains left is also a list of the neighbours still to be served. `dir` is a
condition, like any other, so directions can be calculated with, looked up, or
stored in a state, as they are in the polymers and the snake below.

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

The `per_cell` rates are for a cell on its own, and one rule turns all of them into
reactions between neighbours. `cell(Y)` lets Y be any state, and dividing
by 4 shares the rate among the four neighbours.

A tree takes thousands of years to arrive and seconds to burn, so the rates span
ten orders of magnitude. Nothing in the model deals with that. The compiled
module contains several exact simulation methods, and it switches between them as
the board changes: one that is cheap when little happens, another while a fire is
burning. [Watch it run](https://ihh.github.io/rdc/viewer/?model=fire), and paint
some burning cells to start a fire.

### Rates that change with time

Plants grow by day, and wolves hunt by night. In rdc such a rate is written in two
steps: name a function of time, then say how strongly a rule follows it. In
[`models/test/site_daily.pl`](models/test/site_daily.pl) a cell changes from a to b,
fastest when the sun is highest:

```prolog
time_basis(day, T, sinusoidal(T, 10, 0)).
a => b @ R :- basis(day, G), R = 0.4 * G.
```

- **`time_basis(Name, T, Function)` declares the function.** T is the time.
  `sinusoidal(T, 10, 0)` is a smooth wave between 0 and 1 that repeats every 10
  units. The last argument places the peak, as a fraction of the period: 0 puts it
  at the start, and 0.5 would put it halfway through.
- **`basis(day, G)` fetches its value.** G is how high the wave stands at the moment
  the rule is considered. So the rate is 0.4 at the peak, 0.2 a quarter of a period
  later, and 0 at the bottom.
- **`R = 0.4 * G` uses `=`, not `is`.** `is` would work out a number there and then,
  but G has no single value: it is different at every moment. `=` keeps the formula
  as it stands.

The other shape to know is `periodic`, which joins points by straight lines. This is
"night" in [`models/lib/daily.pl`](models/lib/daily.pl), a header that gives models
a night, morning, day and evening to use:

```prolog
time_basis(night, T, periodic(T, D, [0-1, 0.25-0, 0.75-0])) :- day_length(D).    % peaks at midnight
```

Each point is a fraction of the period and a value. Here the value is 1 at midnight,
falls to 0 a quarter of the way through the day, stays there until three quarters,
and climbs back.

*Why name the functions, rather than write any formula in T?* A rate may only be a
constant plus multiples of basis functions: `0.1 + 0.4 * G` is accepted, and
`G * G` is refused. That is enough for most purposes, and it means the compiler
knows exactly how every rate rises and falls. It can then jump from one event to the
next, instead of cutting time into small steps and hoping they are small enough. It
also keeps a model consistent, since every rule that follows `day` follows the same
day.

### Conway's Life

The rules of Life need only a count of live neighbours. What is unusual about Life,
among models like these, is that every cell acts at the same moment.
[`models/test/life_sync.pl`](models/test/life_sync.pl) does both:

```prolog
world(moore).
cell(dead). cell(alive).
time_basis(generation, _, spike(1)).
dead => alive @ R :- tally(alive, 3), basis(generation, G), R = inf * G.
alive => dead @ R :- tally(alive, N), ( N < 2 ; N > 3 ), basis(generation, G), R = inf * G.
```

**Counting.** `world(moore)` gives a cell eight neighbours, and `tally(alive, N)`
counts those that are alive. As usual in Prolog it can be used either way round:
with a 3 in place of N it is a test, and with N it gives you the number. A reaction
still changes one cell or two. `tally` only lets it look around first.

**Acting together.** `spike(1)` is a third shape for a time basis. It is zero except
at an instant, once every 1 unit of time. A rate that follows it can only act at
those instants, and then every cell acts at once, each seeing the board as it was
just before. How likely a cell is to act depends on the number in front of G: with
0.5 it is 1 − e<sup>−0.5</sup>, about 39%, which gives a probabilistic Life. `inf`
makes it certain, which gives the classic one.

*Why a function of time, and not a "synchronous" switch?* A switch would apply to
the whole model. This way each rule chooses, and can even do both: in
[`models/test/spike_mix.pl`](models/test/spike_mix.pl) the rate `0.1 + 0.5 * G` acts
now and then at random, and also on the beat. The price is that only one-cell
reactions can follow a spike, because two pairs sharing a cell could not both have
their way at the same instant.

[Watch it run](https://ihh.github.io/rdc/viewer/?model=life). Without the spike and
with plain rates, cells act one at a time, which is asynchronous Life:
[`models/test/life.pl`](models/test/life.pl).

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

**Declaring a bond.** A port is part of the state: it holds a direction, or `null`
when it is free. `bond_dir(Name, State, Port, End)` tells the compiler which part of
the state that is. The two lines above say that in a `poly`, the second part is the
`in` end of a bond called `poly_b`, and the third part is the `out` end.

**Moving with it.** When a monomer steps to the next cell, its partners' pointers
are suddenly wrong, and those partners are third and fourth cells that the reaction
never mentioned. `carry(home:poly_b, neighbor:poly_b)` deals with that: the bonds of
the first cell go with it to the second, and the partners' pointers turn to follow.
A move that would leave a partner out of reach cannot happen, so chains wander and
fold without breaking.

**Making and breaking** need no special help, since both ends are in view. The
second rule looks for a free `out` port facing a free `in` port, and points them at
each other: `is_opposite(E, D)` says that E is the direction back. The third rule
undoes it. Free monomers join into chains and rings.

*Why declare bonds, when a pointer is only a direction in a state?* Without the
declaration, you would need a drift rule for every way a chain can bend, each
rewriting up to four cells. With it, the rule stays a reaction between two cells,
and a pointer that nobody points back to cannot arise from a move.

[Watch it run in the sandbox](https://ihh.github.io/rdc/viewer/sandbox.html#modules=polymers).
The same bonds make self-avoiding membranes, RNA that folds and is copied, and
working logic circuits.

### Snake

A game is a model in which some rates depend on the keyboard. `key(K, G)` works as
`basis` does for time: it fetches a value to multiply a rate by. G is 1 where the
player is, if K is the latest key held, and 0 everywhere else, so a rate of
`10 * G` means "ten times a second, while this key is down". On the board, a player
is just a cell whose reactions listen to keys.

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

`step(X, D, C, Y)` is one of the model's own predicates. It answers what happens when
the head moves in direction D into X: C is left behind, and Y takes X's place. The
head leaves a piece of body that points after it.

Its conditions hold something new, *effects*. `swap`, `gain` and `remove` are always
true, so they rule nothing out. They mark the reaction, and when it happens the
player's place moves to the other cell, an apple is scored, or the player is out.
Effects are for what is kept beside the board: which cell each player is in, and the
score. What happens on the board is still said by the arrow.

The tail pulls in separately, one cell a beat, and here random timing would be a
problem. If head and tail each stepped at random they would soon drift apart, and
the snake would stretch and shrink. So both get a clock:

```prolog
clock(head(_), 1000, M) :- pace(P), M is 1 / P.
clock(tail(_, _), 1000, M) :- pace(P), M is 1 / P.
```

`clock(State, Shape, Mean)` makes a cell wait after it enters State, for about Mean,
before it can act. Shape says how regular the wait is: the spread is Mean divided by
√Shape, so 1000 keeps every beat within a few per cent. (A Shape of 1 is as irregular
as an ordinary reaction.) After the wait the usual rates apply. Here they are set
high, by `beat_rate`, so that the clock alone sets the pace. Head and tail keep time
because their clocks agree, and neither knows about the other.

*Why have clocks as well as rates?* A reaction with a rate has no memory: having
waited a long time does not make it any more likely to happen now. That is right for
molecules and wrong for footsteps. You could count beats in the state, but a clock
does it without adding any states.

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

These are scripts, which run beside the simulation and not inside it. `begin` sets up
the board: `forall(Condition, Action)` does the action for every answer to the
condition, here writing a wall in every cell at the edge. `spawn` says where the
player starts. `happen(inf, terminal(lost), 20)` runs its conditions 20 times a
second, perfectly regularly (`inf` is a Shape, as in a clock), and ends the game once
the player has been removed.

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
`?-` line below answers questions about the compiled model, such as
`r(red, X, C, D, R).` for everything red can do.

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
