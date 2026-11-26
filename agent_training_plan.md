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

- The game says what the game means to an agent: which network plays each
  state and what it knows of itself (`drive/3`), and what counts as reward
  (`reward/2`). These are part of the game's semantics and stay in the
  model.
- A trainer file says how to learn. It includes the game, as a build
  configuration includes sources, so one game can have several trainers and
  the game file carries no machine-learning detail.

```prolog
% models/games/gems_train.pl
include('gems.pl').
network(hunter_bot, ...).
train(hunter_bot, ...).
```

## In the game

```prolog
drive(Policy, State, Features).     % which network plays State, and what it knows of itself
reward(Cursor, Meter).              % the change in Meter over a decision interval is the reward
```

States with a `drive/3` answer are played by that policy, so one policy can
cover several types of state; Features is a fixed-length list of numbers, so
states that should look alike get the same list and anything left out is
hidden. The compiler tabulates it over the states, as it does `color/2`, and
checks the length per policy. `finish/1` ends an episode.

```prolog
drive(forager, walker(_, Hunger), [H]) :- H is Hunger / 3.   % its hunger, not its tribe
drive(player, me(_), []).                                    % nothing beyond the screen
reward(player, gems).
```

An agent acts as a human player does: it presses keys, and a key's goal
applies a command (`command/6`, through `keypress/3`) or runs any other
trigger. Its observation is the human view (`wgpu_plan.md`, Input
Representation).

## The network: one term per policy

```prolog
network(Policy, Layers).
```

Layers is a list, read from input to output. The input shape is not written
in it: the compiler infers it from the game, as it infers cell types from
`cell/1`. The field of view comes from `view/2`, the cell channels from the
patch resolution, and the side vector from the keys, the shown meters, the
message flag and the `drive/3` features. Each layer's shape follows from the
one before.

```prolog
network(hunter_bot, [ cells(patch(4)),            % r = 4: 3 * 16 + 2 channels per cell
                      embed(16),                  % 1 x 1 on the cell channels
                      conv(16, 3, 2), conv(32, 3, 2),
                      flatten,
                      join(side),                 % keys, meters, message, drive/3 features
                      dense(64),
                      heads([keys, value]) ]).    % a logit per key, and the value
```

Being Prolog, the sizes can be computed:

```prolog
network(P, [ cells(patch(R)), embed(E), conv(C1, 3, 2), conv(C2, 3, 2), flatten, join(side),
             dense(H), heads([keys, value]) ]) :-
    agent_size(P, small), R = 4, E = 16, C1 = 16, C2 = 32, H = 64.
```

At compile time the network is checked and reported, as the simulator's
certificate is: the shape after each layer, the parameter count (43,049 for
gems at these sizes), and the memory for weights, activations, gradients and
optimizer state against a budget; and a warning if two appearances the
display draws differently render alike at the chosen patch size.

Later layers are more terms in the list: `memory(gru(64))` or
`memory(ssm(...))` between `dense` and `heads`, and
`heads([keys, value, paint(Tools)])` for the painting heads.

## Training: one term per policy, options as a list

```prolog
train(Policy, Method).
```

```prolog
train(hunter_bot, ppo([ envs(64),                  % games run side by side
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

Schedules and curricula are ordinary predicates the trainer calls by name;
they need no syntax of their own:

```prolog
% a curriculum: bigger caves as the agent improves (the game's begin/0 reads stage/1)
train(hunter_bot, ppo([ ..., stage(stage_at) ])).
stage_at(Step, 1) :- Step < 1_000_000.
stage_at(Step, 2) :- Step >= 1_000_000.
```

The game reads `stage/1` in `begin/0`, so a curriculum is a parameter of the
game rather than something the trainer does to it.

Several policies (hunters and a player in one game) are several `train/2`
clauses over one set of rollouts. Self-play opponents could be an option,
`opponents(snapshots(every(200_000)))`.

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

From `network/2` and `train/2`, with the compiled game:

- WGSL kernels for the forward and backward passes of exactly this layer
  list, fused where it pays, with batch and buffer sizes fixed at compile
  time;
- rollout workers: headless games, many per worker;
- a report: parameters, memory, and throughput estimates per step.

## Names, and what is open

| Predicate    | Lives in     | Says                                                     |
|--------------|--------------|----------------------------------------------------------|
| `network/2`  | trainer file | the architecture                                         |
| `train/2`    | trainer file | the method and its options                               |
| `drive/3`    | game         | which policy plays a state, and what it knows of itself  |
| `reward/2`   | game         | the meter an agent maximizes                             |

`network` is a noun a designer might want; `learn/2` or `shape/2` are
alternatives. The option names inside the terms are free: they are data,
not predicates.

Open:

- whether a trainer file may override `drive/3`, to experiment with
  different self-features;
- how evaluation is declared, for instance an option
  `evaluate(episodes(100))` reporting the mean reward with every key held
  exactly when its logit is positive.
