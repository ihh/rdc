# Pipeline: queued requests

Requests made while a batch was running (the workflow of 2026-11-29: the
compiler, Pipeline A and B, and circuits). Each becomes a Pipeline task
once the batch is merged.

## Neck and body

- Every snake segment has a bit: neck or body. A segment starts as neck
  (the head lays neck segments) and decays to body with probability about
  0.25 per cycle, but only if it is not bonded on its tail side to a neck
  segment, so the neck shrinks from its tail end.
- Tail-proximity pulses (the tail-to-head pulses that tell a snake it is
  short) turn neck into body as they pass, and are sometimes used up doing
  so.
- The aim: a short neck region that fluctuates but is renewed, slightly
  different to look at (a little brighter) and vulnerable.
- Cutting the neck sends a doom pulse to the head (the head dies).
- A snake that crashes into a neck segment, its own or another snake's (it
  cannot tell which), dies.
- A snake that crashes into a body segment splices: its head is joined
  onto the tail side of that body, and its neck onto the head side, as in
  ~/nematode (assets/js/rules.js around line 1728: a head that moves into
  its own body cuts the snake there; the stretch from the head to the cell
  it hit is closed into a loop, and the head goes on joined to the rest of
  the body toward the tail). So a snake that crosses itself may make a
  stable loop by splicing. Work out the local, one-pair-reaction form of
  this with bonds (which ports are rewritten, what happens when the cells
  that should be joined are not adjacent), and say what was chosen.
