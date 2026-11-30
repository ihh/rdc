# Pipeline: the next batch (design)

Requested after the five steps of the current batch (death throes and
burning segments, the Moore world, projectiles, arrows, directed castle
walls; spec/pipeline-snake.md). Everything stays a reaction between a cell
and one neighbor, or a site reaction. Hit points, buffs and debuffs are
now built, with 4-bit slots for the time being (spec/pipeline-snake.md,
"Lights, gases, hit points and snake senses (built)"); class and level,
and the rest of this page, are still to come.

## Prerequisite: the bond legality bitmap

Pipeline has bonds, and the compiler builds a bitmap of every legal state
code for the bond checks (lib/rd_bond.pl), which enumerates every legal
state. Hit points, class and level (below) add 7 bits to every runner
state, multiplying them by 128, so that enumeration would grow past a
million states. Replace the bitmap with a structural legality check
first.

(Hit points and one buff or debuff, 6 bits, were built without it: with
15 objects in two 4-bit slots the runner has about 65,000 states on foot.
With 18 objects in 5-bit slots it had about 92,000 and the native compile
still fitted, but the browser's compiler did not; see "Compiler notes"
below. Class and level would multiply the runner's states by 16.)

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

Slots have 5 bits (decided): 31 objects plus none. Built so far: 15, in
4-bit slots for now (a red key; potions of strength, health, antidote,
fire resistance, berserker and an unknown potion; apple; wrench,
pick-axe, full and empty bucket, match, bow, quiver). Meat, a potion of
invisibility and a secret poison were built and left out again (their
effects are defined), since 5-bit slots made the tables too large for the
browser's compiler. The list, 23 objects (25 with bombs in three
strengths), 8 spare:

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
  killing outright). Built, per hazard: spikes and walking into a fire
  kill outright; flames take 3 and set the runner burning; plasma takes 2
  with a chance of killing outright; a snake's bite takes 2; burning and
  poison take them over time.
- **Class and level**: abilities to be decided; many will be shortcuts,
  for example a ranger fires arrows with only a quiver, as if the bow were
  built in.

## Compiler notes

Limits met while building lights, gases, hit points and snake senses,
worked around in the model (lib/ was not changed):

- **Constant first arguments split alternatives.** `cell(busy(push, ...))`
  and `cell(busy(fumble, ...))` were two top-level alternatives, which
  made 17 kinds: dispatch fell back from A and B to A alone, the compile
  took 659 s instead of 356 s and the worst case rose from 11,001 to
  19,736 instructions an attempt. That build also measured puddles beside
  a drain 12% of the time where every other build measures 50%, so the A
  dispatch may have a correctness bug worth a look. A single clause with
  the mode as a field (`busy(M, ...) :- busy_mode(M), ...`) is one kind.
- **Negation over a neighbor grounds it.** `stalls(X, O), \+ way_in(X, D)`
  enumerated every runner state once a runner had 92,000 of them
  (`compile_budget_exceeded`); the turn rule now uses a list without
  pipes and a separate rule for pipes.
- **A helper that only calls another helper is not unfolded.**
  `stalls(X, O) :- stalls_solid(X, O)` left the neighbor whole in the key,
  8,278,681 codes (`case_table_over_budget`); each list is now written out
  flat. The same held for `\+ swallowed(P, _, _)` and
  `\+ ( O == none, mouth(P) )` inside a step's helper: positive helpers
  replace them.
- **Large tables overflow the stack.** `process_rows/7` in
  `lib/rd_analyze.pl` is not tail recursive; a case with about 320,000
  rows exceeds the default 1 GB stack (an early experiment that read a
  64-valued field beside the inventory).
- **Character keys enumerate a state per class of icon reads.**
  `character_keys/6` falls back to one state for each combination of the
  fields the reactions' patterns test and the icons read. With the held
  objects drawn on the runner that was 92,416 states and ran out of stack,
  so the runner's icons read only hit points, buff and facing (256). A
  constant in a runner pattern counts the same way: `me([pickaxe|T], ...)`
  made it 4,864 and ran out of stack again, so the blade is named in the
  body (`blade/1`).
- **Release in a pair reaction is costly.** A cut written with
  `release(neighbor)`, as the flare's `release(home)`, took the worst case
  from 17,000 to 24,000 instructions an attempt, and the compiler ran out
  of stack writing the module; the cut leaves floor, and the partners let
  go of it by ordinary rules (the doom for the out port, and a new rule
  that nulls an in port pointing at floor).
- **A negative value read beside a whole neighbor.** Clearing the
  tail-proximity points (`S0 is max(0, S)`) in the rules that stall a
  head made S part of a key beside the whole fixture field, 454,936
  entries a case in four directions; a stalled head now keeps the field
  and counts up from its points.
- **Meters credit only the source.** `gain/2` adds to the meter of the
  terminal at the source cell, and most damage comes from the other cell
  (a flame, plasma, gas, a bite), so hit points are drawn as pips rather
  than kept in a meter.
- **A fire placed in a fresh scene sometimes lights nothing.** In the
  test of fumes catching from a fire, two scenes in twenty saw no
  ignition at all in 20 ticks, where a single fumes particle beside the
  same fire catches 60 times in 100; the test plays the scene again.
- **Taps and clocks.** A tap stays latched 250 ms by default, less than
  the beat of a clock slower than 4 a second, so a sedated runner (a beat
  of 1/3 s) never took a tap; the model sets `key_latch(_, 400)`. A
  moving snake head's step reads the arrow keys, and an outcome that
  reads a key releases the cell's latched taps, so the step used up a tap
  of b before the breath could fire. Even with b active while held (no
  latch), a moving head never breathed in our trials, though the step and
  the breath had the same rate on the same bond; holding b now holds the
  head's step back (`ahead/3` reads it), and the head breathes instead.
- **Table size and the module writer.** `instrs/3` in `lib/rd_wasm.pl`
  is not tail recursive either: with 3.7 MB of tables (the snake's
  wetness at three levels on 23-bit runner codes) it ran out of the 1 GB
  stack while writing the module; with 6 GB it finished in 804 s.
- **The browser's compiler has less room.** `node
  tests/test_web_compiler.mjs` compiled the model with 2.3 MB of tables but
  ran out of memory at 2.6 MB (in `rd_wasm:data/3`), where the native
  compiler still fits in its 1 GB stack. The snake's step was cut down to
  fit (objects are dealt with in place, before the step).
- **An unchanged source keeps its clock.** A clocked cell whose reaction
  leaves its own state as it was (a runner pushing a crate, a head biting
  or breathing) stays armed and acts again at once, at the beat rate:
  without the waiting state, a held arrow pushed a crate on and on. The
  model adds `reset_clock(home)` to those reactions.
- **Unresolved: Pipeline in the browser's compiler test.** In
  `node tests/test_web_compiler.mjs --all`, Pipeline is the fifth model
  its batch's instance compiles, and that instance runs out of memory
  writing it ("Stack limit (1.0Gb) exceeded" with 64 MB of local stack,
  0.3 GB of global stack and 239,612 choice points, in `rd_wasm`). A fresh
  instance compiles the same model (`rdc.compile`, 2,068,168 table bytes)
  in about 800 s. Making `rd_wasm`'s list and instruction writers tail
  recursive, cutting the choice points the compile leaves behind, or a
  fresh instance per large model would let it through; the model can
  also shed more states (the runner's fumbling state, the hit points of a
  runner in a pipe).

