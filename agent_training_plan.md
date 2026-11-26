# Agent architecture and training, declared in Prolog

A proposal (2026-11-25), not implemented. It complements `wgpu_plan.md`,
which describes the agent (what it sees, what it presses, the network), by
saying how a game and a trainer declare it. The principle is the
simulator's: the Prolog is the reference meaning of the agent and of its
training, and the GPU trainer is a compiled implementation of that program,
checked against it on small cases, as the WebAssembly kernels are checked
against the reference interpreter (`rd_ref`, `--check`).

## Where the declarations live

Two kinds of declaration, owned by different people:

- The game says what the game means to an agent: which policy plays each
  state and what it knows of itself (`drive/3`), and what counts as reward
  (`reward/2`). These are part of the game's semantics and stay in the
  model.
- A trainer file says how to learn. It includes the game, as a build
  configuration includes sources, so one game can have several trainers and
  the game file carries no machine-learning detail.

```prolog
% models/games/gems_train.pl
include('gems.pl').
policy_value(gem_seeker, ...).
learn(gem_seeker, ...).
```

The running example below is real: `models/games/gems.pl` as it stands (a
40 x 40 cave, the player moved with the arrows and dropping stones with
WASD, hunters that catch it, gems to collect, three lives), with an agent,
`gem_seeker`, learning to play the player. It is meant to grow into the
first working trainer.

## In the game

```prolog
drive(Policy, State, Features).     % which policy plays State, and what it knows of itself
reward(Cursor, Meter).              % the change in Meter over a decision interval is the reward
```

States with a `drive/3` answer are played by that policy, so one policy can
cover several types of state; Features is a fixed-length list of numbers, so
states that should look alike get the same list and anything left out is
hidden. The compiler tabulates it over the states, as it does `color/2`, and
checks the length per policy. `finish/1` ends an episode.

For gems, two lines added to the game:

```prolog
drive(gem_seeker, player, []).      % gem_seeker plays the player's state, told nothing more
reward(player, gems).               % and is rewarded for each gem collected
```

A policy is a network, not a type: the states it plays are whatever its
`drive/3` clauses name, a single state as here, a type, or any class of
states across types, each told what its features say and nothing else.

```prolog
drive(runner, me(_), []).                     % dungeon: all four headings, one network
drive(forager, walker(_, Hunger), [H]) :-     % its hunger, not its tribe
    H is Hunger / 3.
drive(hunter, S, []) :- predator(S).          % any states a helper picks out
```

The display still shows what it shows: dungeon's runner sees its own
heading because its icon turns with it (rotate/3), whatever its features
say. Gems' hunters are NPCs, played by their own reactions; a learned
hunter would be a player in the same sense as gem_seeker, with a cursor and
a keyboard of its own.

An agent acts as a human player does: it presses keys, and a key's goal
applies a command (`command/6`, through `keypress/3`) or runs any other
trigger. Its observation is the human view (`wgpu_plan.md`, Input
Representation).

## The policy and value network: one term per policy

```prolog
policy_value(Policy, Layers).
```

The network computes a policy (the key logits, the actor) and a value
(the critic), hence the name. Layers is a list, read from input to output. The input shape is not written
in it: the compiler infers it from the game, as it infers cell types from
`cell/1`. The field of view comes from `view/2`, the cell channels from the
patch resolution, and the side vector from the keys, the shown meters, the
message flag and the `drive/3` features. Each layer's shape follows from the
one before.

```prolog
policy_value(gem_seeker, [ cells(patch(4)),        % r = 4: 3 * 16 + 2 = 50 channels per cell
                           embed(16),              % 1 x 1 on the cell channels
                           conv(16, 3, 2), conv(32, 3, 2),
                           flatten,
                           join(side),             % keys, meters, message, drive/3 features
                           dense(64),
                           heads([keys, value]) ]).   % a logit per key, and the value
```

Being Prolog, the sizes can be computed:

```prolog
policy_value(P, [ cells(patch(R)), embed(E), conv(C1, 3, 2), conv(C2, 3, 2), flatten, join(side),
                  dense(H), heads([keys, value]) ]) :-
    agent_size(P, small), R = 4, E = 16, C1 = 16, C2 = 32, H = 64.
```

For gems the compiler would infer the input as 15 x 15 cells (view(player,
7)) of 50 channels, and a side vector of 29: the eight keys bound in
`key/3` (the arrows and WASD) times three (held, time since pressed, time
since released), the four meters shown (gems, left, lives, stones), and the
message flag; gem_seeker has no features. The heads give eight key logits
and a value.

| Layer                  | Output shape | Parameters |
|------------------------|--------------|------------|
| cells(patch(4))        | 15 x 15 x 50 |          0 |
| embed(16)              | 15 x 15 x 16 |        816 |
| conv(16, 3, 2)         |  8 x 8 x 16  |      2,320 |
| conv(32, 3, 2)         |  4 x 4 x 32  |      4,640 |
| flatten, join(side)    | 512 + 29     |          0 |
| dense(64)              | 64           |     34,688 |
| heads([keys, value])   | 8 + 1        |        585 |
| total                  |              |     43,049 |

At compile time the network is checked and reported, as the simulator's
certificate is: the shape after each layer, the parameter count, and the memory for weights, activations, gradients and
optimizer state against a budget; and a warning if two appearances the
display draws differently render alike at the chosen patch size.

Later layers are more terms in the list: `memory(gru(64))` or
`memory(ssm(...))` between `dense` and `heads`, and
`heads([keys, value, paint(Tools)])` for the painting heads.

## Learning: one term per policy, options as a list

```prolog
learn(Policy, Method).
```

```prolog
learn(gem_seeker, ppo([ envs(64),                  % games run side by side
                        horizon(128),              % decisions per rollout, per game
                        epochs(4), minibatch(512),
                        discount(0.99), gae(0.95),
                        clip(0.2),
                        value_weight(0.5), entropy_weight(0.01),
                        rate(rate_at),             % the learning rate: a predicate of the step
                        decisions(every(0.1)),     % or turns, under turns/1
                        steps(5_000_000),
                        seed(1) ])).

rate_at(Step, R) :- R is 3.0e-4 * max(0.1, 1 - Step / 5_000_000).
```

Options left out take defaults (`lib/rd_agent.pl`): those above, and
`grad_clip(0.5)` (the gradients' global norm), `episode_limit(2000)`
(decisions before an episode is cut, its value carried), `stage(1)`.

Schedules and curricula are ordinary predicates the trainer calls by name;
they need no syntax of their own:

```prolog
% a curriculum: no hunters for the first million steps, then the full cave
learn(gem_seeker, ppo([ ..., stage(stage_at) ])).
stage_at(Step, 1) :- Step < 1_000_000.
stage_at(Step, 2) :- Step >= 1_000_000.
```

The game reads the stage when it builds the cave, so a curriculum is a
parameter of the game rather than something the trainer does to it. In
gems, the clause that places a hunter would ask for it, and leave floor
where a hunter would have gone (every cell needs a state, or the begin/0
clause that writes the cave fails):

```prolog
scatter(H, X, Y, S) :- H =:= 24, stage(St),
    ( St >= 2 -> D is (X + Y) mod 4, S = h(D) ; S = floor ).
```

That needs a read goal, `stage(S)`, giving the trainer's stage in triggers
and 1 in ordinary play: one more built-in, proposed with the rest.

Several policies in one game are several `learn/2` clauses over one set of
rollouts. Self-play opponents could be an option,
`opponents(snapshots(every(200_000)))`.

## Two agents on one board

A second learned agent joins gems: a stalker, a hunter of its own kind that
a second keyboard plays, rewarded for catching the player. The player's
agent forages for gems; the stalker hunts it. This is a proposal on top of
`models/games/gems.pl`, in a variant `models/games/gems_duel.pl`; it needs
`playing/1` and keyboards as channels (`wgpu_plan.md`), not yet built.

The game gains a state, a command clause for it, a catching reaction, a
cursor, a meter and the agent declarations:

```prolog
include('gems.pl').

cell(stalker(D)) :- direction(D).                     % the stalker, facing D
command(go(D), D, stalker(_), floor, floor, stalker(D)) :-  % moves as the player does
    direction(D), move(hunter).
r(stalker(D), player, stalker(D), hurt, 4.0) :-       % catches the player it faces
    gain(lives, -1), gain(catches, 1).
dir(stalker(D), D, 1). dir(stalker(_), _, 0).         % (it catches along its heading)

meter(catches, stock(0, 0, 99)).
begin :- write(30, 30, stalker(2)), place(hunter, 30, 30).
view(hunter, 7).

% one set of keys; each keyboard moves the cursor it plays
key(K, all([latest([up, down, left, right]), repeat(160, 80)]),
    ( playing(C), keypress(C, go(D), D) )) :- key_dir(K, D).

drive(gem_seeker, player, []).
drive(stalker_bot, stalker(_), []).
reward(player, gems).
reward(hunter, catches).
```

The command `go(D)` has a clause for each state that can move, so the same
keys serve both players: the keyboard playing `player` moves the player,
the one playing `hunter` moves the stalker. (Gems' own key/3 clauses, which
name `player`, would be replaced by this one.)

The trainer gives each policy its network and its learning:

```prolog
% models/games/gems_duel_train.pl
include('gems_duel.pl').

policy_value(P, Layers) :- member(P, [gem_seeker, stalker_bot]), small_net(Layers).
small_net([ cells(patch(4)), embed(16), conv(16, 3, 2), conv(32, 3, 2),
            flatten, join(side), dense(64), heads([keys, value]) ]).

learn(gem_seeker, ppo([ envs(64), horizon(128), steps(10_000_000), seed(1) ])).
learn(stalker_bot, ppo([ envs(64), horizon(128), steps(10_000_000), seed(2) ])).
```

Both agents act in the same games, so one set of rollouts feeds both
learners, each from its own observations, presses and rewards. The game is
general-sum (gems and catches are different meters), and each agent learns
against the other as it improves, so neither faces a fixed opponent; an
option `opponents(snapshots(every(500_000)))` would let each also meet
earlier versions of the other, which steadies learning when one agent gets
far ahead. When the player loses its last life, `finish/1` ends the
episode for both.

Several stalkers playing one policy are several cursors (hunter1, hunter2,
...), each with its own keyboard and the same `drive/3` answer: they share
the network's parameters, and each contributes its own experience to its
learning. The stalker's view and sight follow its own cursor (`view/2`,
`sight/2` per cursor already exist).

## The reference semantics

These are what the compiled trainer must match: slow, written for small
sizes and for testing.

- The forward pass, a relation over lists:

  ```prolog
  forward(Policy, Params, Observation, Logits, Value).
  ```

- Generalized advantage estimation, a recursion over a rollout read
  backwards:

  ```prolog
  gae([], _, _, _, 0.0, []).
  gae([step(R, V, Done)|T], VNext, G, L, A, [A|As]) :-
      gae(T, VNext, G, L, A1, As), next_value(T, VNext, VNext1),
      Mask is 1 - Done, Delta is R + G * VNext1 * Mask - V,
      A is Delta + G * L * Mask * A1.
  ```

- The loss: the clipped surrogate, value and entropy terms as arithmetic
  over a minibatch. With key presses, the log-probability of an action is
  the sum over keys of the log-sigmoid of each key's choice (held or not).

- A rollout: the game run headless, the agent deciding at its decision
  times. It uses the same game layer and simulator as play (triggers
  compiled by `lib/rd_pattern.pl` where they can be), so what is learned is
  what is played.

## Checking the compiled trainer

- Forward passes and losses agree with the Prolog numerically on small
  networks.
- The GPU's automatic gradients agree with finite differences of the Prolog
  loss.
- A short training run from a fixed seed gives the same learning curve on a
  CPU implementation and on the GPU, within tolerance.

## What the compiler would produce

From `policy_value/2` and `learn/2`, with the compiled game:

- WGSL kernels for the forward and backward passes of exactly this layer
  list, fused where it pays, with batch and buffer sizes fixed at compile
  time;
- rollout workers: headless games, many per worker;
- a report: parameters, memory, and throughput estimates per step.

## Names, and what is open

| Predicate        | Lives in     | Says                                                     |
|------------------|--------------|----------------------------------------------------------|
| `policy_value/2` | trainer file | the architecture                                         |
| `learn/2`        | trainer file | the method and its options                               |
| `drive/3`        | game         | which policy plays a state, and what it knows of itself  |
| `reward/2`       | game         | the meter an agent maximizes                             |
| `stage/1`        | game (read)  | the trainer's curriculum stage; 1 in ordinary play       |
| `playing/1`      | game (read)  | the cursor a key goal's keyboard plays (wgpu_plan.md)    |

The option names inside the terms are free: they are data, not
predicates.

Open:

- whether a trainer file may override `drive/3`, to experiment with
  different self-features;
- shaping the reward by mortality. For now the reward is `gems` alone.
  Losing lives already costs the agent through the critic: the meter
  `lives` is in its side vector, so a position is worth less with fewer
  lives, and the last life ends the episode (`finish/1`) and with it every
  later gem. The trainer must treat `finish/1` as a true end (no value
  carried past it), but carry the value forward when a rollout is cut short
  only because a batch is full. A clean, general recipe for shaping by
  mortality is left for later;
- how evaluation is declared, for instance an option
  `evaluate(episodes(100))` reporting the mean reward with every key held
  exactly when its logit is positive.
