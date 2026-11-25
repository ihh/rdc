WebGPU can be used to train agents for all playable states, using small actor-critic networks seeing the visible neighborhood (as determined by play rules), aiming to maximize score. During play, these networks drive the actions of as many playable agents as the GPU will support.

(Alternatively, WebGPU could be explored as a fast simulation alternative for advancing simulation state. (Can update disjoint neighborhoods in parallel.) This can be an owner config option: GPU used for fast simulations (art worlds), or NPC simulation (agent worlds). Put this on yold for now though.)

Here is a plan for the agent model.

# Minimal Convolutional Actor-Critic Agent

## Overview

A small convolutional actor-critic neural network for playing
2D lattice-based games from visual observations.

The model is game-agnostic: it receives an RGBA representation
of the player's field of view, rather than a symbolic encoding
of game-specific cell types.

The actor and critic share a convolutional feature extractor
and a fully connected hidden layer, with separate output heads.

The initial architecture is feedforward, with no persistent
internal memory.

## Game Configuration

The following parameters are supplied by the game:

| Parameter  | Description                    |
|------------|--------------------------------|
| fov_width  | Field of view width in cells   |
| fov_height | Field of view height in cells  |
| num_actions| Number of discrete actions     |

The game defines the mapping between action indices and their
semantics (e.g. north, south, east, west, no-op).

These parameters determine the model dimensions. They are not
additional input features, and are fixed for a given model.

## Input Representation

The observation is a tensor of shape:

    [fov_height, fov_width, 4]

Each spatial position corresponds to one lattice cell.

The four channels are:

- R: red colour component, in [0, 1]
- G: green colour component, in [0, 1]
- B: blue colour component, in [0, 1]
- A: binary visibility mask, either 0 or 1

The RGB channels encode the visual appearance of a cell.
The model has no explicit knowledge of the correspondence
between colours and game objects.

The alpha channel encodes line of sight:

- A = 1: cell is currently visible.
- A = 0: cell is currently unobservable.

For unobservable cells, all RGB components must be zeroed
to prevent information leakage.

    R = A * R
    G = A * G
    B = A * B

This distinguishes a visible black cell (0,0,0,1) from an
unobservable cell (0,0,0,0).

The observation contains no privileged information about
the hidden state of the game.

Observations should use a consistent spatial reference frame,
preferably centered on the player.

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

    RGBA observation
          |
    Convolution + ReLU
          |
    Convolution + ReLU
          |
       Flatten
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

The first layer has four input channels.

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

The actor is a linear projection from the shared latent
representation to num_actions logits:

    logits = W_actor * z + b_actor

The policy is a categorical distribution:

    pi = softmax(logits)

During stochastic action selection:

    action ~ Categorical(pi)

During deterministic evaluation:

    action = argmax(logits)

The model should expose raw logits so that training code
can compute numerically stable log probabilities.

### 4. Critic Head

The critic is a linear projection from the shared latent
representation to a single scalar:

    V = W_critic * z + b_critic

V estimates the expected discounted future return under
the current policy, conditional on the observation.

There is no output activation on the critic head.

## Example Model Dimensions

For a 16 x 16 field of view, five possible actions,
and the default architecture hyperparameters:

| Layer       | Output shape | Parameters |
|-------------|--------------|------------|
| Input       | 16 x 16 x 4  |          0 |
| Conv1 + ReLU|  8 x 8 x 16  |        592 |
| Conv2 + ReLU|  4 x 4 x 32  |      4,640 |
| Flatten     | 512          |          0 |
| Dense + ReLU| 64           |     32,832 |
| Actor       | 5            |        325 |
| Critic      | 1            |         65 |
| Total       |              |     38,454 |

The parameter count includes all weights and biases.

At FP32 precision, model weights occupy approximately
150 KiB, excluding activations, gradients and optimizer
state.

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
- Softmax / log-softmax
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

RGBA is a compact, game-independent input representation.

Unlike one-hot categorical encoding, RGB introduces
geometric relationships between colours. These need not
correspond to semantic relationships between objects.

If this proves problematic, an optional trainable 1 x 1
convolution followed by ReLU can be inserted before
the spatial convolutional layers. This would allow the
model to learn a nonlinear per-cell colour embedding.

The initial model should omit this additional layer
until there is evidence that it is useful.

Flattening preserves the spatial ordering of the final
feature map, but makes the fully connected layer dependent
on the configured field of view dimensions.

A model trained with one field of view size cannot
directly accept arbitrary alternative dimensions.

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

The feedforward architecture serves as the baseline
against which these extensions can be evaluated.

