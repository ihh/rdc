# Agent training: implementation plan

A plan (2026-11-25) for building what `wgpu_plan.md` (the agent: what it
sees, what it presses, the network) and `agent_training_plan.md` (the
declarations: `drive/3`, `reward/2`, `policy_value/2`, `learn/2`) describe.
The first target is the running example: `gem_seeker` learning to play the
player in `models/games/gems.pl`, trained in the browser on the GPU.

The principle is the simulator's: a reference, then a compiled
implementation checked against it at every stage. Here that is a CPU
reference of the network and of training (JavaScript, itself checked
against a Prolog reference on tiny cases), and the WebGPU kernels checked
against the CPU reference.

## Stages

Each stage ends with tests that pass in `make test` (or, for the GPU, in a
browser test page), and is committed on its own. Stages 1 to 3 need no GPU
and no machine learning.

### 1. Language and runtime prerequisites

- **Keyboards as channels.** `Game.keyDown(code, channel = 0)` and
  `keyUp`; per-channel key state (held keys, guard timers, the latest key);
  key bindings evaluated per channel; the replay log records the channel.
  The viewer is channel 0.
- **`playing(Cursor)`**, a read goal: the cursor the running key goal's
  channel plays. It needs a way to say which channel plays which cursor:
  see "Decisions needed". Channel 0 plays `player` by default, so
  existing games work unchanged.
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

### 2. The headless environment (`runtime/rd_env.mjs`)

An `Env` wraps a `Simulation`, a `Game` and a play instance (Prolog, for
`begin/0` and any trigger the pattern compiler did not take), with no DOM:

```js
env.reset(seed)                       // a new game: begin/0, the trainer's stage
env.agents()                          // [{cursor, channel, policy}], from drive/3 and the seats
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
logic. The compiler warns when two appearances drawn differently collide at
r and suggests 8.

Tests (node): observations of a hand-built board against expected arrays
(view window, visibility flags, the side vector's key times and meters);
rewards from a scripted gems episode; `done` at `finish/1`; a decision
interval of 6 ticks; turns.

### 3. Compiling the agent declarations (`lib/rd_agent.pl`)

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

### 4. The CPU reference (`runtime/rd_nn_ref.mjs`)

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

### 5. The WebGPU kernels (`runtime/rd_gpu_nn.mjs`)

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

### 6. The trainer (`viewer/train.html`, `runtime/rd_trainer.mjs`)

- **Rollout workers.** Web workers, each with its own play instance
  (swipl-wasm, about 0.5 s to load and some tens of MB) and several
  environments. Gems runs 3,000 ticks in about 230 ms with compiled
  triggers, so at 6 ticks a decision one worker gives about 2,000
  decisions a second; eight workers, about 16,000, and five million
  decisions in some five minutes. The environments, not the GPU, set the
  pace.
- **The loop.** Workers send observations; the GPU computes the presses
  for the batch and sends them back; after `horizon` decisions, the
  advantages and `epochs` passes of minibatch updates on the GPU; then the
  next rollout. Observations travel by transfer, or through a
  SharedArrayBuffer where the page is cross-origin isolated.
- **Reporting.** Mean episode return, episode length, losses, entropy,
  decisions a second, as a live chart; periodic evaluation episodes with
  every key held exactly when its logit is positive.
- **Checkpoints.** Parameters and the optimizer's state, saved to a file
  the player can download and to IndexedDB, with `agent.json`'s hash so a
  checkpoint is never loaded into a different network.
- **Seeds.** Each environment's seed from the run's seed; runs are
  reproducible on the CPU reference, and on the GPU up to the order of
  floating-point reductions.

Milestone: gem_seeker collects gems reliably in gems, beating a random
presser by a clear margin in mean return, from the training page.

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

## Decisions needed

1. **Seats.** How a game says which channel plays which cursor. A
   declaration such as `seat(Channel, Cursor)` (one more name), or a
   convention (channel N plays the N-th cursor placed), or the trainer
   assigning agents to the cursors `drive/3` covers.
2. **GPU tests.** Node with Dawn's WebGPU bindings (an npm dependency,
   tests stay in `make test`), or a browser test page run headless
   (no dependency; needs a browser in the test run).
3. **Where training runs.** The browser page is the plan; a node trainer on
   Dawn would also allow long runs without a tab open.
4. **Evaluation.** An option in `learn/2`, `evaluate(episodes(100))`, or a
   separate step.

## Order of work and size

Stages 1 to 4 are ordinary engineering in this codebase, each a few
sessions of work. Stage 5 is the new kind of work (WGSL kernels and their
checks); stage 6 is mostly plumbing once 2 and 5 exist. The first moment
something learns is the end of stage 4, on the toy game, on the CPU.
