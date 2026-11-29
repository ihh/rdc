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
- When the cells to be joined are not adjacent, the snake pushes the other
  snake's segment instead, the segment keeping its bonds; that may nudge
  the other snake into a configuration that can be spliced. If the push is
  not possible, the snake crashes and dies. The general idea: snakes can
  still crash and kill themselves, but they get graceful, useful default
  behaviors (turning, splicing, pushing, entering pipes) wherever those are
  available.

## Terrain underfoot

- Four terrain states: earth, paved, grass, mud. Floor cells carry one,
  and so do outdoor things that move over surfaces (characters, the snake,
  water, arrows and other projectiles, gases): a mover standing on a cell
  remembers the terrain underneath, to put it back when it leaves. Things
  already doing a lot of work, such as pipes and their riders, do not need
  it.
- Terrain affects motion speed.
- Water interacts with it: water turns earth into mud and is used up; the
  same happens more slowly on grass, with a higher chance that the water
  is just absorbed. Mud becomes grass or other plants at a slow rate, and
  bare earth at about the same rate.
- Cost: four terrain values multiply every outdoor mover's states by 4.

## Day and night

- A day/night square wave and a synchronized sinusoid (time bases), both
  influencing lighting (an ambient level that follows a time function) and
  growth (of grass and other plants).
- Compiler: Pipeline runs on the clocked kernel; time-dependent rates are
  not yet supported with clocks and site reactions (rdc.pl). A compiler
  task.

## Trees and plants

- Trees and other plants grow gradually by spreading to fertile
  (non-paved) ground, at rates the day/night cycle modulates.
- They can be cut into sticks (which can be picked up) and other cuttings,
  such as herbs (which can be pushed; later, crafting procedures for
  potions will use them).

## Wind, and more pushables

- Wind: a directed, non-lethal gas (in the gas framework, with a heading)
  that now and then delivers an impulse to a pushable object in its
  direction, through the existing impulse rules.
- Runners are pushable (snakes are not): they take impulses like crates,
  from other runners, wind, rope and impulse chains. This should simplify
  rules that special-case the runner (being pulled by rope, knockback).
- Rope units are pushable, and an impulse a rope unit takes travels along
  the rope like a taut pulse. (The rope batch, Pipeline B, was briefed
  before this; this is a follow-up on its rope.)
