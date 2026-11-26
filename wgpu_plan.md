WebGPU can be used to train agents for all playable states, using small actor-critic networks seeing the visible neighborhood (as determined by play rules), aiming to maximize score. During play, these networks drive the actions of as many playable agents as the GPU will support.

(Alternatively, WebGPU could be explored as a fast simulation alternative for advancing simulation state. (Can update disjoint neighborhoods in parallel.) This can be an owner config option: GPU used for fast simulations (art worlds), or NPC simulation (agent worlds). Put this on hold for now though.)

Here is a plan for the agent model. The sections from "Decisions for this
codebase" on record how it fits rdc (agreed 2026-11-25); where they differ
from the generic sketch above them, they take precedence.

# Minimal Convolutional Actor-Critic Agent

## Overview

A small convolutional actor-critic neural network for playing
2D lattice-based games from visual observations.

The model is game-agnostic: it receives the player's field of
view as the display draws it, rather than a symbolic encoding of
game-specific cell types.

The actor and critic share a convolutional feature extractor
and a fully connected hidden layer, with separate output heads.

The initial architecture is feedforward, with no persistent
internal memory.

## Game Configuration

The following come from the game (see "Decisions for this codebase"):

| Parameter   | Source in rdc                                         |
|-------------|-------------------------------------------------------|
| fov_width   | 2R+1, from view(Cursor, R)                            |
| fov_height  | 2R+1, likewise                                        |
| num_keys    | the distinct keys of the key/3 answers and input_key/2 |
| reward      | reward(Cursor, Meter)                                 |
| policies    | drive(Policy, State, Features)                        |

They determine the model dimensions. They are not additional input
features, and are fixed for a given model.

## Input Representation

The agent sees what a human player sees, summarized: the cells of its view
as the display draws them, the state of its keyboard, the meters on the
screen, and whether a message is waiting. It sees no internal state the
display does not show; a game decides what is visible by what it draws.

### Cells

Each cell of the view is rendered as the display draws it (its background
colour, then its icon in its tint, rotated by rotate/2,3), at a low
resolution of r x r pixels (default r = 4), RGB in [0, 1]. Space-to-depth
turns each cell's patch into 3 r^2 channels, so the cell input is

    [fov_height, fov_width, 3 r^2 + 2]

The last two channels are per-cell flags from sight/2 and remember/1:

- visible: the cell is in line of sight now;
- remembered: the cell is out of sight and shows what was last seen there.

A cell that is neither has all channels 0. A cell that is remembered
shows its last-seen patch, which gives a feedforward model some memory
under the game's own rules.

The engine checks the resolution: if two states the display draws
differently render to the same r x r patch, the compiler warns and
suggests a larger r (8). States drawn identically are identical to a human
too, and are no loss.

A state's appearance comes from tables the compiler already builds per
state (colour, icon, tint, angle). Distinct appearances are far fewer than
states (cavern_large: 263,680 states, a few dozen appearances), so the
renderer keeps an atlas of patches keyed by appearance and a per-state
appearance index; an observation is a gather from it, cheap on the GPU.
The icons (SVG) are rasterized once per model, in the browser or by a
WebAssembly rasterizer under node, not per step.

### Keyboard, meters, message

A vector of:

- per key: held (0 or 1), the time since it was last pressed, the time
  since it was last released (on a capped or logarithmic scale): what the
  key guards read;
- the value of each meter the game shows (show/4), scaled by its range;
- 1 if a say/1 or pause/1 message is waiting, else 0;
- the agent's own features, from drive/3 (below).

This vector joins the flattened cell features at the dense layer.

### Orientation

A game may declare orient(Cursor), a display predicate: the view turns so
that the cursor's icon points up (by the angle rotate/2,3 gives its state).
Human players see the same rotated view; the trainer does not rotate
anything itself and imposes no symmetry. Worlds whose keys mean absolute
directions (compass, side) do not declare it, and keys are never remapped.

## Architecture Hyperparameters

Suggested initial defaults:

| Parameter       | Default       |
|-----------------|---------------|
| conv_channels   | [16, 32]      |
| conv_kernel_sizes| [3, 3]       |
| conv_strides    | [2, 2]        |
| conv_paddings   | [1, 1]        |
| hidden_size     | 64            |
| activation      | ReLU          |

Each convolutional layer has trainable weights and biases.

The number of convolutional layers is configurable.
Kernel sizes are assumed to be square.

All convolutions use zero padding.

## Network Architecture

    Cell input (space-to-depth patches and flags)
          |
    1 x 1 convolution + ReLU   (a per-cell embedding of its patch)
          |
    Convolution + ReLU
          |
    Convolution + ReLU
          |
       Flatten, joined with the keyboard / meter / message / self vector
          |
    Dense + ReLU
          |
       Shared latent vector
        /              \
    Actor head      Critic head
        |              |
    Action logits   State value

### 1. Convolutional Encoder

A sequence of convolutional layers extracts spatial
features from the observation.

For each convolutional layer l:

    X[l+1] = ReLU(Conv2D(X[l], W[l], b[l]))

The first convolution sees the per-cell embedding (16 channels by default).

Convolutional weights are shared across spatial positions.

For an input spatial dimension D, kernel size K,
stride S, and padding P, the output dimension is:

    D_out = floor((D + 2*P - K) / S) + 1

With kernel size 3, stride 2 and padding 1, each layer
approximately halves the spatial dimensions, rounding up.

### 2. Shared Fully Connected Layer

Flatten the final convolutional feature map:

    x = flatten(X_final)

Project into a shared latent representation:

    z = ReLU(W_hidden * x + b_hidden)

The dimension of z is hidden_size.

Both actor and critic receive the same latent vector.

### 3. Actor Head

Actions are key presses. The actor gives one logit per key; over the next
decision interval each key is held with probability sigmoid(logit),
independently, so taps, holds and chords are all possible:

    logits = W_actor * z + b_actor          (num_keys)
    held_k ~ Bernoulli(sigmoid(logits_k))

During deterministic evaluation a key is held when its logit is positive.
The model exposes raw logits so that training code can compute numerically
stable log probabilities.

Every agent action is a key press, and a key is bound to a command (the
game's two-cell rewrite, applied with keypress/3). That is a realistic
layer, and harmless: a game or a training shim can bind one key per
command.

A later extension adds painting: a small head choosing a tool (a built-in
palette tool, a Prolog tool from paint/3, or none), and a spatial head, a
1 x 1 convolution on the cell-grid features giving one logit per visible
cell, choosing where. Placements go through the game's paint log, so they
replay and spend from supply meters as a human's do.

## Example Model Dimensions

For gems (view(player, 7): 15 x 15; keys: four arrows and WASD; four meters
shown; no self-features), r = 4 and the default hyperparameters:

| Layer                  | Output shape | Parameters |
|------------------------|--------------|------------|
| Cell input             | 15 x 15 x 50 |          0 |
| 1x1 conv + ReLU        | 15 x 15 x 16 |        816 |
| Conv1 + ReLU           |  8 x 8 x 16  |      2,320 |
| Conv2 + ReLU           |  4 x 4 x 32  |      4,640 |
| Flatten + vector (29)  | 541          |          0 |
| Dense + ReLU           | 64           |     34,688 |
| Actor (8 keys)         | 8            |        520 |
| Critic                 | 1            |         65 |
| Total                  |              |     43,049 |

The vector: 8 keys x 3, 4 meters, 1 message flag. At FP32 the weights
occupy about 170 KiB, excluding activations, gradients and optimizer state.

## Parameter Count

For each convolutional layer:

    params = K * K * C_in * C_out + C_out

For the shared fully connected layer:

    params = flattened_size * hidden_size + hidden_size

For the actor head:

    params = hidden_size * num_actions + num_actions

For the critic head:

    params = hidden_size + 1

## Batched Execution

The model accepts a batch of independent observations.

Logical input shape:

    [batch_size, fov_height, fov_width, 4]

Output shapes:

    logits: [batch_size, num_actions]
    values: [batch_size, 1]

Each observation is processed independently using the
same model parameters.

Batching allows simultaneous policy evaluation and
training across multiple game instances.

The physical tensor layout in memory is an implementation
detail and need not match the logical tensor layout.

## Training

The model is compatible with actor-critic reinforcement
learning algorithms, including PPO and A2C.

The training objective generally combines:

    L = L_policy + c_value * L_value - c_entropy * entropy

where:

- L_policy is the policy optimization loss.
- L_value is the value prediction loss.
- entropy is the entropy of the action distribution.
- c_value and c_entropy are configurable coefficients.

Gradients from both output heads propagate through the
shared fully connected layer and convolutional encoder.

The model architecture should remain independent of
the particular reinforcement learning algorithm,
optimizer, reward function and environment simulation.

## WASM / WebGPU Implementation

The intended execution environment is a browser-based
game engine running in WebAssembly, with optional
WebGPU acceleration for neural network computation.

The initial model requires only the following mathematical
operations and their derivatives:

- 2D convolution
- Dense matrix multiplication
- Bias addition
- ReLU
- Sigmoid / log-sigmoid (key presses); softmax / log-softmax (the
  painting heads, later)
- Loss computation
- Gradient accumulation

A general-purpose automatic differentiation framework
is not required for this fixed architecture.

Maintain a CPU/WASM implementation as a correctness
reference and performance baseline for GPU acceleration.

The proposed architecture has not been benchmarked;
its learning efficiency and execution throughput must
be established experimentally.

## Architectural Considerations

Rendered patches are a compact, game-independent input that matches what a
human sees, and do not grow with the number of states. The 1 x 1
convolution on the space-to-depth patches learns a nonlinear per-cell
embedding of an appearance, so colours need not carry geometric meaning.

Flattening preserves the spatial ordering of the final feature map, but
makes the fully connected layer dependent on the field of view, which
view/2 fixes per game.

## Future Extension: Persistent Memory

The visibility mask makes partial observability explicit.

The feedforward model cannot remember previously visible
objects or distinguish observation histories that produce
identical current observations.

A memory module can subsequently be inserted between the
shared latent vector and the actor/critic heads:

    Observation
        |
    Convolutional encoder
        |
    Shared latent vector
        |
    Stateful memory module <--> Persistent internal state
        |
    Actor and critic heads

Candidate memory architectures include:

- GRU or LSTM
- Diagonal state space model (SSM)
- Selective SSM with input-dependent memory updates
- Fixed-spectrum multiscale SSM
- Spatially structured SSM

Each independent game instance would maintain its own
internal memory state while sharing model parameters.

Memory should be reset at episode boundaries.

The feedforward architecture, with remember/1's remembered cells in its
input, serves as the baseline against which these extensions can be
evaluated.

# Decisions for this codebase

Agreed 2026-11-25. Nothing here is implemented yet.

## Agents are players

An agent plays as a human does: it sees the display (Input Representation)
and acts by pressing keys (Actor Head). It is one cursor and one keyboard.
Learned NPCs without a cursor are out of scope: a game that wants a learned
NPC gives it a cursor and a keyboard.

## Keyboards are channels

Key presses arrive on parallel channels, one per keyboard, as from several
terminals connected to one server; live multiplayer could one day work the
same way. Each channel has its own key state (held keys, guard timers, the
latest key). A key's goal finds the cursor its keyboard plays with a
built-in goal, playing(Cursor):

    key(K, G, ( playing(C), keypress(C, go(D), D) )) :- key_dir(K, D).

A single-player game is one channel playing the cursor `player`; models
that name `player` directly keep working. A keyboard joins through a
trigger that places a cursor for it. The replay log records each key
event's channel. An agent is a channel fed by a network.

## Which network, and what it knows of itself

    drive(Policy, State, Features)

States with an answer are played by that policy, so one policy can cover
several types of state; Features is a fixed-length list of numbers, the
agent's knowledge of its own state, so states that should look alike get
the same list and anything left out is hidden. The compiler tabulates it
over the states, as it does color/2, and checks the length per policy.

    drive(forager, walker(_, Hunger), [H]) :- H is Hunger / 3.   % its hunger, not its tribe
    drive(player, me(_), []).                                    % nothing beyond the screen

## Reward

    reward(Cursor, Meter)

The change in Meter over a decision interval is that agent's reward;
finish/1 ends the episode. Agents in one game may pursue different meters.

## Decision times

About ten decisions a second in real time, holding the chosen keys for the
interval; in a turn-based game, when the player is ready to act (turns/1).
A cap on the decision rate keeps agents to human-like reflexes if wanted.

## Throughput

Training runs games headless and faster than real time, many instances in
workers. The kernel is not the limit (tens of millions of attempts a
second); triggers, each a run of Prolog (about 0.1 ms), are. The pattern
compiler (lib/rd_pattern.pl) compiles the common trigger shapes to
JavaScript so that refills, respawn checks, endings and key goals applying
a command run without Prolog.

## Open

- How a game assigns keys to players when there are several, if not by
  playing/1 alone.
- The painting heads' brush radius and spray rate (fixed per tool at first).
- The GPU simulation alternative (on hold).
