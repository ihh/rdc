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

## Objects, revised

Supersedes the object list in spec/pipeline-next.md (Pipeline A built 15
objects in 4-bit slots; this is the target, in 5-bit slots).

- **Potions with side effects**, by probability when drunk:
  - strength, and berserker half the time;
  - fire resistance, and berserker a third of the time;
  - healing (every hit point back), and antidote two thirds of the time;
  - unknown: invisibility, sedation or poison, drawn when drunk.
  There is no separate antidote, invisibility or berserker potion;
  invisibility and sedation come only from the unknown potion.
- **Food**: any food picked up (an apple, a three-course banquet) becomes
  the one object "food", worth +1, +2 or 0 hit points when eaten (a good
  meal, an excellent meal, spoiled). The outcome could be shown with the
  terminal message popup later.
- **Weapons**: the wrench is folded into the pick-axe (which also turns
  pipes and breaks walls). Damage to monsters: pick-axe +2 (can break when
  used as a weapon), sword +3 (a new object, not easily broken), stick +1
  (breaks all too easily), bare hands 0. Class and level adjustments may
  come. Combat with monsters is not designed yet (only water on flames so
  far); monsters are to come, and combat with snakes works differently.
- **Combat** (sketch): the weapon numbers are modifiers to a 1d20 attack
  roll, also modified by both sides' type, class, level, hit points,
  buffs, terrain, orientation and inventory. In the reaction model an
  attack is a pair reaction of attacker and defender whose outcomes (hit,
  miss) have the probability that 1d20 plus the modifiers beats the
  target, worked out at compile time per pair of states. Such a rule reads
  nearly every field of both cells; folding the modifiers through small
  helper sums (an attack bonus and a defense bonus) keeps its table keyed
  on the sums.
- **Shield**: a new object (defense modifier).
- **The list**, 24 objects (25 with a crafted secret poison) of 31: keys
  of 4 colors (4); potions of strength, fire resistance, healing, and
  unknown (4); food (1); pick-axe, sword, stick, torch, shield (5); full and empty
  bucket (2); match, flask of oil (2); bow, quiver, fire quiver (3); bomb
  (1); magic scrolls, 2 kinds (2).
