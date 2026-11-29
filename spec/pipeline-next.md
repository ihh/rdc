# Pipeline: the next batch (design)

Requested after the five steps of the current batch (death throes and
burning segments, the Moore world, projectiles, arrows, directed castle
walls; spec/pipeline-snake.md). To be built once that batch is merged.
Everything stays a reaction between a cell and one neighbor, or a site
reaction.

## Prerequisite: the bond legality bitmap

Pipeline has bonds, and the compiler builds a bitmap of every legal state
code for the bond checks (lib/rd_bond.pl), which enumerates every legal
state. Hit points, class and level (below) add 7 bits to every runner
state, multiplying them by 128, so that enumeration would grow past a
million states. Replace the bitmap with a structural legality check
first.

## Pipes

- **Curved segments**, four of them (north to east, east to south, south
  to west, west to north). Entering from one of the two curved ends turns
  the rider deterministically into the other; entering from either of the
  other two sides passes straight through.
- **Meeting head on in a pipe.** Two runners, or two snakes, swap places
  and pass each other. A runner and a snake both die invisibly: both
  cursors are removed and both cells go back to empty pipe, with no
  corpse.

## Erasable units

Any character walking into one destroys it and moves in, with a success
probability per attempt (a failed attempt costs the beat):

- loose dirt, ash: 100%;
- spider webs: 75%;
- thick spider webs, broken wood, bracken: 50%.

A unit with a tripwire bond port is a sensor: it is bonded to the tail of a
wire, and when it is destroyed the wire's port points at nothing and the
wire sends a pulse along to what it drives.

## Fire

- Fires now and then toss out short-lived **embers** with a low chance of
  igniting flammables.
- **Mild and hot flames.** Mild flames burn wood; hot flames also melt
  iron (iron walls). Each kind of flammable says which flame it makes.
- **Bombs** of a few strengths. A detonation sends out a blast wave whose
  strength drops by one per cell (a radius of about the strength) and
  turns into flames behind it.

## Objects

Weapons are a class of object, each with its own success probabilities
(breaking, cutting, fighting): the pick-axe, a sword, a stick. A weapon
that cuts (pick-axe, sword) cuts a stick from wood. A flask of oil poured
on broken wood makes it burn hot, on a stick makes a torch, on a quiver
makes a fire quiver (fire arrows).

Slots have 5 bits (decided): 31 objects plus none. The list, 23 objects
(25 with bombs in three strengths), 8 spare:

- keys of 4 colors (4);
- potions: strength (pushes boulders), health (restores every hit point)
  (2);
- food: apple (+1 hit point), meat (+2) (2);
- weapons and tools: wrench, pick-axe, sword, stick, torch (5);
- full bucket, empty bucket (2);
- match, flask of oil (2);
- bow, quiver, fire quiver (3);
- bomb (1);
- magic scrolls, 2 kinds, effects to be decided (2).

## Characters: hit points, class, level

- **Runners only.** Each runner has 8 hit points (3 bits), a character
  class (2 bits: fighter, thief, magician, ranger) and a level (2 bits).
  Snakes have none of these.
- **Damage.** Some damage takes hit points before death (at 0), some
  kills outright, and some does both (takes hit points, with a chance of
  killing outright). Which hazard does which is to be decided per hazard.
- **Class and level**: abilities to be decided; many will be shortcuts,
  for example a ranger fires arrows with only a quiver, as if the bow were
  built in.
