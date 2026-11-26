# Agent training: implementation plan

A plan (2026-11-25) for building what `wgpu_plan.md` (the agent: what it
sees, what it presses, the network) and `agent_training_plan.md` (the
declarations: `drive/3`, `reward/2`, `policy_value/2`, `learn/2`) describe.
The first target is the running example: `gem_seeker` learning to play the
player in `models/games/gems.pl`, trained in the browser on the GPU.

The setting is a website where people build small worlds and train agents
to play them, shaping an agent's character by the worlds and levels it
learns on, on a phone, and share worlds and agents. Training therefore runs
in the browser, phones included, and agents are shared between identical
or compatible worlds (see "Sharing agents").

The principle is the simulator's: a reference, then a compiled
implementation checked against it at every stage. Here that is a CPU
reference of the network and of training (JavaScript, itself checked
against a Prolog reference on tiny cases), and the WebGPU kernels checked
against the CPU reference.

## Stages

Each stage ends with tests that pass in `make test` (or, for the GPU, in a
browser test page), and is committed on its own. Stages 1 to 3 need no GPU
and no machine learning.

### 1. Language and runtime prerequisites (done)

- **Channels.** A channel is who is acting: it bundles that party's
  inputs, a keyboard now, a pointer and painting tools later. A cursor is a
  place on the board. A channel plays one cursor or none. By default each
  cursor has a channel of the same name that plays it, so in every game so
  far the two look like one thing and nothing needs declaring; channels
  without cursors (a painter who only sprays, say) come later, when a game
  declares them. `Game.keyDown(code, channel = 'player')` and `keyUp`;
  per-channel key state (held keys, guard timers, the latest key); key
  bindings evaluated per channel; the replay log records each event's
  channel. The viewer's keyboard is the channel `player`.
- **`playing(Cursor)`**, a read goal: the cursor the running key goal's
  channel plays (it fails for a channel with no cursor). Agents are
  channels, and rewards attach to channels: `reward(player, gems)` names
  the channel `player`.
- **`drive(Policy, State, Features)`**, compiled in `lib/rd_game.pl`:
  tabulated over the legal states (as `color/2` is), the feature length
  checked per policy; written to `model.json` as, per policy, its state
  codes and their feature vectors.
- **`reward(Cursor, Meter)`**, compiled to a map from cursor to meter.
- **`stage(S)`**, a read goal: the trainer's curriculum stage, 1 in
  ordinary play.
- **`orient(Cursor)`** (the display turning with the cursor's icon) can
  wait: gems does not need it.

Tests: two channels driving two cursors in a test game; replay with
channels; `drive/3` and `reward/2` tables in `model.json`; rejections for a
non-ground or wrong-length feature list.

### 2. The headless environment (`runtime/rd_env.mjs`) (done, but for 2b and 2c)

An `Env` wraps a `Simulation`, a `Game` and a play instance (Prolog, for
`begin/0` and any trigger the pattern compiler did not take), with no DOM:

```js
env.reset(seed)                       // a new game: begin/0, the trainer's stage
env.agents()                          // [{channel, cursor, policy}], from drive/3 (the state under the cursor)
env.observe(agent) -> { cells, side } // Float32Arrays, the layout of agent.json
env.step(presses)                     // presses: per agent, a bit per key, held for one decision
  -> { rewards, done, info }          // rewards: per agent, the meter's change; done: finish/1
```

- **Decision times.** In real time, a decision every `round(0.1 * 60)`
  ticks (the `decisions(every(T))` option); under `turns/1`, when the agent's
  cursor is ready. Between decisions the chosen keys stay held.
- **Cells.** For each cell of the agent's view (`view/2`), its appearance's
  r x r RGB patch (space-to-depth, 3 r^2 values) and two flags, visible and
  remembered (from `Game.visible` and `remember/1`), zero where unseen. A
  per-state appearance index (colour, icon, tint, angle) is compiled into
  `model.json`; the patches come from an atlas (stage 2b).
- **Side vector.** Per key of the agent's keyboard: held, time since
  pressed, time since released (capped at 1 s, scaled to [0, 1]); each shown
  meter, scaled by its range (a stock meter by its maximum, a count by the
  board size); the message flag; the `drive/3` features.
- **Episode ends.** `finish/1` ends an episode (terminal); a rollout cut
  short when a batch is full is not an end (the value is carried forward).

#### 2b. The appearance atlas

The patches are rasterized once per model. In the browser, an
OffscreenCanvas (usable in workers) draws each appearance's tile at r x r
with smoothing on, as the viewer draws tiles; under node (the tests), a
stub atlas of solid colours, which is enough to test the environment's
logic.

#### 2c. Workers without Prolog

Each play instance (swipl-wasm) costs tens of megabytes, too much to load
in every worker on a phone. Workers need Prolog only for what the pattern
compiler did not take: `begin/0` (always) and the rare uncompiled trigger.
So one instance on the main thread builds each new board (`begin/0`, the
trainer's stage) and hands it to a worker; workers run the simulator and
the compiled triggers only. A game whose triggers do not all compile still
trains, with Prolog in its workers, and the designer is told which
triggers fall back. The compiler warns when two appearances drawn differently collide at
r and suggests 8.

Tests (node): observations of a hand-built board against expected arrays
(view window, visibility flags, the side vector's key times and meters);
rewards from a scripted gems episode; `done` at `finish/1`; a decision
interval of 6 ticks; turns.

### 3. Compiling the agent declarations (`lib/rd_agent.pl`) (done)

A trainer file (`models/games/gems_train.pl`, which includes `gems.pl`) is
compiled with the game:

```
swipl rdc.pl -- models/games/gems_train.pl out/gems_train
```

writes `model.wasm` and `model.json` as now, and `agent.json`: per policy,
the layer list with every shape inferred (the cells from `view/2` and the
patch size, the side vector from the keys, shown meters and features), the
parameter count and memory (weights, activations for the batch, gradients,
Adam state), the key list, the reward meter, the `learn/2` options with
schedule predicates (`rate_at/2`, `stage_at/2`) tabulated over the steps
they will be asked for (at every thousandth step, say). Errors for a layer
list that does not fit (a stride larger than the map, `heads` without
`keys`), for an option the method does not know, and for a policy with no
`drive/3` states.

Tests: gems_train compiles to the table in `agent_training_plan.md`
(43,049 parameters); rejections.

Done (`tests/test_agent.mjs`): the input in `agent.json` is also checked
against the observations `rd_env.mjs` builds, and the signature against a
trainer file that differs only in its learning options (the same) and one
with a different patch size (different). A convolution's kernel and stride
may be no larger than its map.

### 4. The CPU reference (`runtime/rd_nn_ref.mjs`) (done)

Plain JavaScript over Float32Arrays, written for clarity:

- the layers: `embed` (a 1 x 1 convolution), `conv(C, 3, 2)` with zero
  padding, `flatten`, `join(side)`, `dense`, the heads; ReLU;
- forward over a batch, and the backward pass written out by hand for this
  fixed set of layers (no general automatic differentiation);
- the loss: the clipped surrogate over key presses (a Bernoulli per key: the
  log-probability of a press pattern is the sum of log-sigmoids), the value
  loss, the entropy; generalized advantage estimation;
- Adam, gradient clipping by global norm.

A Prolog reference (`lib/rd_learn_ref.pl`) of the forward pass, the
advantages and the loss, for tiny networks, as in
`agent_training_plan.md`; the JavaScript reference must match it.

Tests (node): gradients against finite differences of the loss, layer by
layer; the JavaScript against the Prolog on tiny networks; a toy game
(walk right to a coin, a few states) learned to near-optimal return in a
few thousand steps on the CPU alone, which tests the whole loop without the
GPU.

Done (`tests/test_learn.mjs`, `runtime/rd_ppo.mjs` for the loop). The
reference computes in doubles, so gradients check tightly; the GPU's f32
will be compared within a tolerance. The toy game is
`models/test/corridor.pl`: the coin at either end, so the walker must look.
What the toy game taught: with a smaller network (`dense(16)`), fewer games
or a weaker entropy bonus, some seeds collapse early to walking always one
way and never recover. With `dense(32)`, 8 games and entropy weight 0.01,
ten seeds out of ten learn, in 1,500 to 14,000 decisions. A later check
(2026-11-26) of a longer corridor (start 2 to 5, coin at 1 or 6, view 5,
sight 4) learned with and without `remember/1` alike, six seeds each: the
coin starts in sight and walking toward it keeps it there, and a held key
(in the side vector) already carries the chosen direction. So the earlier
failure of the longer corridor was the collapse, not the coin leaving the
view. Testing `remember/1` needs a game where a cue seen early decides a
later move after it has gone out of sight (a T-maze), with something that
breaks the hold-the-key shortcut; a test game for when memory
(`remember/1`, `memory(gru(N))`) is worked on.
`learn/2` gained two options: `grad_clip` (0.5, the global-norm clip) and
`episode_limit` (2,000 decisions, after which an episode is cut and its
value carried).

### 5. The WebGPU kernels (`runtime/rd_gpu_nn.mjs`) (done)

WGSL generated from `agent.json`, with every size a constant:

- forward: the 1 x 1 embedding and the dense layers as matrix products, the
  3 x 3 stride-2 convolutions direct (the maps are tiny: 15 x 15, 8 x 8),
  one workgroup per observation for the convolutional part;
- backward: the same kernels transposed; gradient reductions over the
  batch;
- the loss and its reductions, Adam updates, the global-norm clip;
- buffers: parameters, Adam moments, a rollout buffer (cells, side, presses,
  log-probabilities, values, rewards, done flags) sized from `learn/2`.

Tests (in a browser test page, run by `make` through a headless browser,
or under node with Dawn's WebGPU bindings: see "Decisions needed"): forward
outputs and gradients against the CPU reference on random weights and
inputs, within f32 tolerance; one PPO update from a fixed batch giving the
same new parameters as the CPU reference, within tolerance.

Done (`tests/test_gpu_nn.mjs`, under node with Dawn). Forward outputs agree
within 4e-7 (relative), gradients within 6e-7 of the largest, and the
parameters after two Adam updates within 5e-6 (gem_seeker, rate 1e-3). Two
changes from the plan:

- The whole training loop runs under node as well as in the browser.
  `rd_ppo.mjs` takes a learner (`CpuLearner` or `GpuLearner`), and the test
  learns the corridor on the GPU in node (about a second).
- Parameter gradients are summed over the batch in two steps (one thread per
  parameter and 16 samples, then a sum per parameter) rather than one thread
  per parameter over the whole batch: the embed layer has only 816
  parameters, so the one-step form left the GPU mostly idle (533 decisions a
  second on gem_seeker; 1,260 with partial sums).

One kernel needed rewriting. The convolution's input gradient, written with
signed `%` and `continue`, gave wrong sums for odd columns under Dawn on
Metal; written with explicit guards it agrees. The cause was not found; the
test catches it, layer by layer.

Speed on gem_seeker (`tools/train_bench.mjs`, 16 games on one thread, an
AMD Radeon Pro 580X): 1,264 decisions a second with the GPU, 173 on the CPU
reference. The games take 1.2 of the GPU run's 1.6 s, so from here the
games set the pace, as expected; workers (stage 6) are the next speedup.

### 6. The trainer (`viewer/train.html`, `runtime/rd_trainer.mjs`)

- **Rollout workers.** Web workers, each running several environments
  (without Prolog where the triggers compile: stage 2c). Gems runs 3,000
  ticks in about 230 ms with compiled triggers, so at 6 ticks a decision one
  worker gives about 2,000 decisions a second: on a desktop with eight
  workers about 16,000, five million decisions in some five minutes; on a
  phone with two to four workers, a few times longer. The environments, not
  the GPU, set the pace.
- **Interruptions.** Phone browsers throttle or stop background tabs:
  training checkpoints often and resumes from the last checkpoint.
- **Without WebGPU.** Where it is missing, training falls back to the CPU
  reference (stage 4), with a smaller network.
- **The loop.** Workers send observations; the GPU computes the presses
  for the batch and sends them back; after `horizon` decisions, the
  advantages and `epochs` passes of minibatch updates on the GPU; then the
  next rollout. Observations travel by transfer, or through a
  SharedArrayBuffer where the page is cross-origin isolated.
- **Reporting.** Mean episode return, episode length, losses, entropy,
  decisions a second, as a live chart.
- **Validation.** Every so often, episodes on held-out seeds and on levels
  the agent never trained on, with every key held exactly when its logit is
  positive and nothing learned from them: they track how well the agent
  generalizes, keep the best checkpoint, and allow early stopping. On the
  website they also answer "how good is my agent?". A fixed test set, for
  comparing shared agents on standard levels, can come later.
- **Checkpoints.** Parameters and the optimizer's state, saved to a file
  the player can download and to IndexedDB, with `agent.json`'s hash so a
  checkpoint is never loaded into a different network.
- **Seeds.** Each environment's seed from the run's seed; runs are
  reproducible on the CPU reference, and on the GPU up to the order of
  floating-point reductions.

Milestone: gem_seeker collects gems reliably in gems, beating a random
presser by a clear margin in mean return, from the training page.

Progress (2026-11-26): the page (`viewer/train.html`, `viewer/train-worker.js`,
`runtime/rd_trainer.mjs`) trains in one worker that runs the games, Prolog
and the network (the GPU through the worker's `navigator.gpu`), with the
canvas atlas (2b), validation keeping the best parameters, and checkpoints
in IndexedDB and as files. Tested in headless Chrome
(`tests/test_train_page.mjs`). The agent's atlas now follows the viewer's
appearance exactly (`runtime/rd_appearance.mjs`); before, the stand-in drew
black where `color/2` was silent, where the viewer hashes a colour. Rollout
workers without Prolog (2c) followed: the trainer's worker runs `begin/0`
for each new game and sends a begin script (its recorded effects), from
which a worker without Prolog builds the same board; workers act with a CPU
copy of the network (about 1 ms a decision for gem_seeker) and send one
rollout per update, so the GPU does only the updates. A model whose
triggers do not all compile trains with its games in the trainer's worker.
Validation is now spaced to at most a quarter of the decisions played.
Still to come: the CPU fallback's smaller network.

The gem_seeker milestone, first under node (2026-11-26, GPU, games on one
thread, `learn/2` as in `models/games/gems_train.pl`). The first run learned
nothing: the untrained agent presses each key about half the time, the
drop keys included, and walled itself in with permanent stones (a random
presser made 66 moves and collected no gems in 2,000 decisions). With
stones that crumble (a game change, ten seconds on average), a random
presser collects 0.69 gems per episode, and in 40 minutes (2.5 million
decisions) gem_seeker went to 12.7 gems per episode while training
(sampled presses) and 11.4 in validation (keys held where the logit is
positive), on the same cave every episode. Its episodes shortened from
2,000 decisions to about 900: it collects, then loses its lives to the
hunters, since only gems are rewarded. The general fix for an agent's
starting key distribution is in `rate_unification_plan.md` (idle rates).

### 7. Playing with learned agents

The viewer loads a checkpoint and binds a policy to a channel: at each
decision the agent's observation goes through the network and its presses
go to its channel. With 43,049 parameters a forward pass on the CPU takes
well under a millisecond, so live play needs no GPU; the GPU is for
training and for many agents at once.

### 8. Two agents (`models/games/gems_duel.pl`)

The proposal in `agent_training_plan.md`: a stalker on a second channel,
two policies learning from one set of rollouts, each its own update;
snapshots of earlier opponents later.

## Decided (2026-11-25)

- Channels and cursors: as in stage 1 (a channel per cursor by default,
  channels without cursors later).
- GPU tests run under node with Dawn's WebGPU bindings (the `webgpu`
  package), in `make test`.
- Training runs in the browser, phones included.
- Validation, not a separate evaluation step: held-out seeds and levels,
  best checkpoint kept (stage 6).

## Sharing agents

At first an agent is shared between identical worlds, and between
different but compatible ones: worlds with the same game-level interface,
which is what the network's shape depends on. Two worlds are compatible for
a policy when their `agent.json` interfaces agree: the view's size and
patch resolution, the keys (names and order), the shown meters (names,
order and ranges), the self-features' length, and the decision interval.
Appearances may differ (the patches are rendered per world), and so may
the board, the rules and the levels. The compiler writes an interface
signature (a hash of those fields) into `agent.json`, and a checkpoint
loads only where the signature matches.

Deeper portability, an agent moving between worlds with different keys,
meters or views, would need a standard body that each world maps onto (a
fixed view, a fixed key set, meters by role). It is on the interesting
list, after the first working trainer: possible, given that the interface
already presents one virtual keyboard and display, but it might also be
limiting.

## Order of work and size

Stages 1 to 4 are ordinary engineering in this codebase, each a few
sessions of work. Stage 5 is the new kind of work (WGSL kernels and their
checks); stage 6 is mostly plumbing once 2 and 5 exist. The first moment
something learns is the end of stage 4, on the toy game, on the CPU.

## Interesting, for later

Ideas agreed to be worth doing, after the first working trainer, roughly in
order of interest.

- **Exploration where rewards are sparse.** The entropy bonus as a schedule
  (a predicate of the step, as `rate_at/2`). A curriculum through `stage/1`,
  for instance the coin near the start in early stages and farther later;
  varied layouts already act as one, the easy ones giving the first rewards.
  A novelty bonus, a small intrinsic reward for rarely seen states under the
  agent's view, as a `learn/2` option (`novelty(W)`), for when a game needs
  it. A gentler discount does not help an agent that never reaches the
  reward.
- **A memory test game.** A T-maze: a cue seen early decides a later move
  after it is out of sight, with something that breaks the shortcut of
  holding the chosen key. For testing `remember/1` and recurrent layers
  (`memory(gru(N))`).
- **Memories that fade** with time, if a game wants forgetting.
- **Deeper portability** of agents between worlds with different keys,
  meters or views (see "Sharing agents").
- **The simulation on CPU threads, and on the GPU** where it pays
  (`gpu_simulation_plan.md`, on hold).
