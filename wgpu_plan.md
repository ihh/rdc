WebGPU can be used to train agents for all playable states, using small actor-critic networks seeing the visible neighborhood (as determined by play rules), aiming to maximize score. During play, these networks drive the actions of as many playable agents as the GPU will support.

Alternatively, WebGPU can be explored as a fast simulation alternative for advancing simulation state. (Can update disjoint neighborhoods in parallel.) This can be an owner config option: GPU used for fast simulations (art worlds), or NPC simulation (agent worlds).
