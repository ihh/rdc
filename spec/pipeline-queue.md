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

### Neck and body (built)

Built in step 2 of the batch of 2026-11-30. What was chosen:

- `sn/6`: a last field, neck or body. The head lays neck; a new tail (from
  a contraction, or a lone head's first step) is body. A neck segment
  whose in partner is body, or that is a tail, turns into body at 0.25 a
  beat (1.5 a second); a pulse that passes into a neck segment, or is taken
  up by one, turns it into body and is used up one time in ten (half the
  time made a snake of 4 or 5 cells short too seldom). A moving snake keeps
  a neck of about 3 segments. The neck is drawn a little brighter and
  glows a little more.
- **Cutting the neck** leaves a doomed cell instead of floor; the doom runs
  to the tail as before and toward the head too (a segment whose in port
  points at a doomed cell is doomed, a head whose in port does dies).
- **Crashing into a neck kills.** A lone head, or one veering off a castle
  wall, dies against any segment, as before.
- **Splicing, the one-pair form.** The pair is the head (cell h, moving D)
  and the body segment X ahead (in port Xi toward A, out port Xo toward
  B). The head moves into X's cell with X's in port, which joins it to A
  (A already points at that cell). The cell h becomes a neck segment with
  the head's old in port (so the old neck still points at it) and an out
  port at B. Only h and X are written, so B's in port, still at X's cell,
  is relinked by a second reaction between the new neck segment and B
  (the neck points at B and B does not point back), at 3,000 a second, so
  that it outruns a tail's beat. B is diagonal to h exactly when Xo is at
  right angles to D, so segments may bond diagonally (both ports of a
  segment take all 8 directions; a head's in port stays orthogonal).
  Splicing into another snake exchanges the two snakes' tails; a snake
  crossing its own body closes the stretch from B to its old neck into a
  loop with no head and no tail, which stays.
- **Not adjacent: push or crash.** When Xo lies along D, B is two cells
  from h, in the very cell X would be pushed into, so the push cannot keep
  X's bonds either, and the snake crashes and dies; so does a head
  running into a tail (no in port to take) or into a segment whose in port
  is diagonal. Pushing a segment with diagonal bonds (which only splices
  make) is left out.
- To keep the tables affordable, pulses pass and necks decay only along
  orthogonal bonds, and the relink runs only along diagonal ones. With
  diagonal bonds in every snake rule the browser's compiler ran out of
  memory.
- 248,905 states in 22 bits, 2,573 cases, 1,765,568 table bytes; 129 s cold natively; the
  browser's compiler builds it in 134 s (1.29 GB resident).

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

### Terrain underfoot (built, with deviations)

Built in step 3 of the batch of 2026-11-30:

- Four terrains: earth (bare floor, `floor` as before), paved, grass and
  mud (`ground(T)`, the 16th top-level kind).
- **Who carries it.** Puddles carry the terrain under them, `puddle(T)`.
  The runner does not: it swaps places with the ground it steps onto, as
  with floor, so terrain it crosses shifts a cell back along its path.
  Carrying it was built first (the runner's tie and terrain folded into one
  field of 6 values, and the snake, gases and projectiles carrying it too):
  1.17 million states at first, then 445,519 with only the runner and
  puddles carrying it, which the native compiler built in 195 s and the
  browser's compiler did not (it ran out of its 1 GB stack). The fields on
  the snake, gases and projectiles are there but always earth: these keep
  to bare earth (the snake stalls at other ground, gas does not spread onto
  it, an arrow waits before it and falls). Flames turn at it, thrown
  objects land before it, pushed objects stop at it, fragments do not
  wander onto it, and rope laid over it leaves earth.
- **Speed**: a step into grass goes 0.85 of the beats it is tried, into mud
  half; a beat that does not go is spent all the same (`reset_clock/1`).
- **Water**: a puddle on earth leaves mud at 0.2 a second; on grass it
  leaves mud at 0.05 and is absorbed at 0.15; on mud it is absorbed at
  0.1; on paving it stays. Mud dries to grass or to earth at 0.01 a second
  each (plants other than grass come with step 4). Near a drain the earth
  turns to mud and holds a puddle about a third of the time.
- **Combat**: the terrain bonuses (mud -1 attack and defense, paved +1
  defense) are in the helper sums, `footing/3`, but since the runner does
  not know the ground under it its fights count earth.
- The level has paving at the head of the hall and grass and mud by its
  puddle.
- 248,911 states in 22 bits, 2,702 cases, 1,831,552 table bytes; 136 s cold natively; the
  browser's compiler builds it in 142 s (1.28 GB resident).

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

### Day and night, trees and plants (built, with deviations)

Built in step 4 of the batch of 2026-11-30:

- Two time bases on a day of 120 s (`day_length/1`): `night`, a square
  wave (piecewise linear with short ramps at dusk and dawn, so it is
  exact), and `sun`, a sinusoid peaking at noon and crossing its mean at
  dusk and dawn. The clock starts at noon.
- **Lighting**: the viewer's ambient level is a constant, so daylight
  comes through sky windows, `fixed(sky(day))` and `fixed(sky(night))`,
  fixtures whose site reactions follow the square wave and which give a
  broad warm light by day. One sits in the rock above the hall. An
  ambient level that follows a time function is a viewer and compiler
  item ("Compiler notes").
- **Plants**: trees and bushes (fixtures) spread onto fertile neighbors
  (earth, grass, mud; not paving) at rates that follow the sun: per bond,
  0.002 by night to 0.01 at noon for a tree, 0.004 to 0.02 for a bush (53
  spreads by day against 7 by night in the test). Mud grows into a bush
  at 0.003 a second. Plants and herbs burn.
- **Cutting**: a blade (pick-axe or sword) cuts a tree into a stick (an
  object, picked up with g) and a bush into a herb, a pushable fixture of
  mass 1. The stick takes the shield's place among the 15 carried objects
  (the shield's rules stay, behind `full_objects/0`).
- The level has a tree at the head of the hall, a bush in the chamber and
  a sky window above the hall; the vault's shield is a stick.
- 248,923 states in 22 bits, 2,750 cases, 2,048,064 table bytes; 148 s cold natively; the
  browser's compiler builds it in 155 s (1.44 GB resident).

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

### Wind, and more pushables (built, with deviations)

Built in step 5 of the batch of 2026-11-30:

- **Wind** is a gas with a heading, `gas(wind(D), _)` (4 kinds): it is born,
  dies and spreads as gases do and drifts toward D at 12 a second per bond,
  so a fan, `fixed(vent(wind(D)))`, sends a stream downwind. It is neither
  poisonous nor flammable. At 0.5 a second per bond it gives what is
  downwind an impulse toward D: pushable objects through the existing
  impulse rules, runners (below) and rope.
- **Runners are pushable** (snakes are not). An untied runner that takes an
  impulse (wind, a moving pushable object with chance passes/3 for a
  runner's mass of 3, or a strong runner walking into it) is shoved: it
  becomes a rider out of the pipes, `pp(shove, Inv, HP, D)`, goes a cell
  toward D on the pipe clock and lands there (or in place when stopped,
  passing the impulse to a pushable object; spikes and fire kill it). As
  a rider it keeps its inventory and hit points and loses its buff. The
  rope rules that pull a runner (haul) were left as they were.
- **Rope**: wind makes a loose rope unit taut, a tension that travels along
  the rope as tensions do. A unit is not moved by an impulse: moving it
  needs the cell beyond, outside the pair, and a taut pulse is what the
  rope already carries.
- No fan was placed in the level: a gust that shoves the runner breaks the
  scripted route test.
- Fire arrows now exist only when fire quivers are carried
  (`object(firequiver)`): their projectile kind doubled the rays' cases,
  and without that the browser's compiler did not fit this step (every
  version of it ran out of the 1 GB stack, even with one wind direction
  and no shoving).
- 257,091 states in 22 bits, 2,956 cases, 2,060,608 table bytes; the
  browser's compiler builds it in 165 s (1.39 GB resident), close to its
  limit.

## Hands, classes, pushable crafting (requested 2026-11-30)

Supersedes "Objects, revised" below and the queued idea of a `shoved` tie
value. Compiler support: derived keys (compiler round 4) key combat on
sums; the tables index fields by their true radix, so a field need not
have a power-of-two number of values.

### Pushable runners

A runner carries an impulse field, `imp(none | n | e | s | w)`, as a
crate does, in place of the shove rider `pp(shove, ...)`. A runner with
an impulse moves a cell in its direction and stops; its facing, buff and
inventory are untouched. Rules for walking, using and fighting match
`imp = none` (a test, not a key); only the shove rules key on the
direction. Tied runners are not shoved (the runner has no port; see
below).

### Two hands

The inventory is two slots: the dominant hand and the non-dominant hand.
Some objects go only in one of them. Only the object in the dominant hand
is a weapon. Keys:

- rotate the dominant hand with the cell in front;
- rotate the non-dominant hand with the cell in front;
- rotate all: the cell in front, the dominant hand and the non-dominant
  hand in turn, where the hand restrictions allow.

The buff field and the hands are one field of legal triples (buff,
dominant, non-dominant), not three bit fields. Berserker and poisoned are
debuffs that live in the non-dominant hand: becoming berserk or poisoned
loses what that hand held. When the debuff comes from a particle that is
used up in the same reaction (a particle of poison gas), the object is put
in the cell the particle leaves; otherwise it is destroyed. They stay exclusive with the other buffs, so
a triple holds at most one buff or debuff. The derived keys read the
triple as one field, so attack and defense remain sums of one-field
lookups.

### The rope end

The tie field goes. A tied runner holds the rope end as an object,
`rope_end(loose)` or `rope_end(taut)`, carrying the runner's share of the
rope's tension as the tie field did. u with a coil turns the coil into a
rope end (the coil becomes the rope's first unit); u with the rope end
lets go. A tied runner fights with what its other hand allows.

### Inventory objects

Inventory is kept for multipurpose tools, keys, and the class objects.
Everything else lies in the level as a pushable cell state.

- empty;
- food (diverse as a cell state, generic once picked up: +1, +2 or 0);
- pick-axe (dominant only): turns pipes and works other cells, and is a
  blade;
- shield (non-dominant only);
- stick; torch (a burning stick, also the match);
- coil of rope; rope end (carried rope);
- empty bucket; full bucket;
- bomb;
- class weapons: dagger (thief or magic user, a blade), bow (fighter:
  comes with arrows and is used up in the end, as a quiver is), poisoned
  quiver (ranger);
- class objects: sword (fighter, dominant only, a blade), lock-pick set
  (thief), wand (magic user), quiver (ranger);
- healing potion (stays identified when picked up); unidentified potion
  (picking up any other potion turns it into this);
- keys: copper, brass and iron, each a skeleton key for its own kind of
  door.

Debuffs in the non-dominant hand: berserker, poisoned.

### Classes

Runners carry a class (fighter, ranger, thief, magic user) and a level, 1
to 4. An object of another class is not picked up: to that runner it is a
pushable. A ranger who picks up a bow gets a quiver; a ranger fires
arrows from a quiver alone, with no bow.

A runner can drink any potion lying in front of it, with that potion's
own effect, without picking it up. This is how strength, fire
resistance, invisibility and speed are had.

### Pushables and crafting

Most things in the level are pushable cell states: scrolls and potions of
every kind, herbs, treasure, crates. A crafting reaction is a pair
reaction in which A reacts with B only while A carries an impulse onto
B's cell (pushing a potion onto a potion mixes them). A magic user makes
the first potions by using a full bucket on herbs cut from plants.

Magnets are shelved for now. (A magnet would send invisible directed
particles out in the four directions, passing through some walls and
giving ferromagnetic pushables an impulse toward the magnet.)

### Treasure and guilds

Treasure is pushable: coins (low value) and gemstones (high value).
Leveling up takes bringing treasure to your guild. Proposed local form: a
guild is a fixture per class, `guild(Class, Credit)`; treasure pushed into
it (a crafting reaction: treasure with an impulse onto the guild) is used
up and adds its value to the credit (coins 1, gemstones 4); a runner of
that class walking into its guild with credit enough for its next level
goes up a level and the cost comes off the credit (cost and credit cap to
be tuned). The runner need not be next to the guild when the treasure
arrives, since the credit waits in the guild.

Keys stay inventory objects because pushables cannot go through pipes;
other key and door pairs may be pushable where a puzzle never needs a key
pushed through a pipe.

### Doors that lock again

Doors are not pipes (pipes strip buffs and keep debuffed runners out).
A door has a kind (copper, brass, iron) and is locked or unlocked. Its
key, a skeleton key kept when used, unlocks and locks it again. A runner
walking into an unlocked door changes places with it, and the door,
displaced, remembers the direction it came from: `door(Kind, back(D))`.
As soon as that cell is free the door snaps back into it. Snakes smash
through unlocked doors (the door is destroyed) and bounce off locked
ones. Nothing is pushed through a door.

### Combat between characters (queued, not built)

Requested during step 5: a damaging attack on an unbuffed victim makes it
berserk with chance 0.8 and, independently, turns it to face the attacker
with chance 0.8; attacks go the way the attacker faces, and the victim's
defense is -1 when it faces 90 degrees off and -2 with its back turned; an
uncontrolled character (`idle(G)` in its rates) attacks a neighbor it
faces now and then, more often when berserk. Not built: the browser's
compiler is at its limit (see above), the snake's bite with the victim's
facing in its key would have about 86,000 rows (a bite keyed on the
runner's terrain, 98,784 rows, already ran the native compiler out of
stack), and a runner attacking a runner keys on both runners' weapons,
shield, hit points, buffs and facing (about half a million rows). Runners
fight only snakes so far.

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

### Objects, buffs and combat (built)

Built in Pipeline step 1 of the batch of 2026-11-30, with these
deviations:

- **15 objects carried, not 25.** With all 25 in 5-bit slots Pipeline had
  638,355 states; the native compiler built it in 199 s, but the
  browser's compiler ran out of its 1 GB stack in every attempt. The
  build carries 15 (`core_object/1`, 4-bit slots): the red key; the four
  potions; food; the pick-axe, sword and shield; both buckets; the match;
  bow and quiver; the coil. The other ten (keys of three more colors,
  stick, torch, flask of oil, fire quiver, bomb, two scrolls) are defined
  with their rules and looks (`extra_object/1`, enabled by
  `full_objects/0`), and tests for them run when they are in. Doors of
  all four colors exist.
- **Objects are atoms** (`red_key`, `gold_scroll`): `key(C)` made each slot
  a tagged union with sparse codes (105 values for 26 objects).
- **The wrench is gone**: the pick-axe turns pipes (kept, 2 failures in
  10) and still breaks walls (used up). The level's wrench is a second
  pick-axe.
- **One buff at a time**, so a potion's side effect replaces its main
  effect: strength is berserker rage half the time; fire resistance is
  fire resistance, speed or berserker rage, a third each; healing restores
  every hit point and cures poison two times in three; the unknown potion
  is invisibility or poison, half and half (sedation dropped, as the user
  asked). A berserker pushes as if strong (its rage does not wear off by
  pushing). Food is +1 half the time, +2 a quarter, nothing a quarter.
- **Speed** is a buff (8 buffs in 3 bits: none, strength, fire resistance,
  berserker, invisibility, speed, poisoned, burning): a fast runner's clock
  has half the mean delay. A poisoned, burning or berserk runner cannot
  enter a pipe (it turns to face it); any other buff is lost on the way in.
- **Combat**: P(hit) = 1 / (1 + exp(-(A - D))), with attack/3 and
  defense/3 as helper sums. Class and level are not fields: every runner is
  a thief of level 1 (`class_level/2`), so they add 0. The weapon in the
  first slot adds to attack (pick-axe +2, sword +3, stick +1); a shield
  counts only when worn in the last slot (+1 defense): a shield in any slot
  made the bite's analysis enumerate every inventory beside the head's
  fields, past the compile budget. Buffs (attack, defense): strength +1, +1;
  fire resistance -1, +2; berserker +2, -1; invisibility +3, +2; speed +2,
  +3; poisoned -2, -1; burning -1, -2. Terrain arrives with step 3. The
  fights: a runner cutting a snake segment (snake defense 0), a lone head
  cutting with the weapon in its mouth, and a snake biting a runner (snake
  attack 0, tried every beat by a long snake and 0.3 of the beats by a
  short one, which keeps the old rates against a runner with no bonuses).
  A weapon breaks at a blow with chance 0.25 (stick), 0.05 (pick-axe) or
  0.01 (sword).
- **No fumbling state.** A kept object that fails, and a missed blow,
  leave the runner as it was with `reset_clock(home)`, which spends the
  beat; `fumble/4` had about 170,000 states with 5-bit slots.
- **The snake's mouth** holds at most 8 values (the keys carried, pick-axe,
  sword, buckets, match): a fourth bit doubled the head's clock-bound
  tables.
- **Rope subtlety** as asked: g facing a line unit of a rope steps the
  runner into its cell, unties it from its own rope, the unit behind holds
  it (tied with the unit's tension; untied if there was none) and the unit
  ahead lets go; a loose unit becomes a coil in the first empty slot (none
  with no empty slot).
- **New objects in the level**: a sword at the head of the hall and a
  shield in the vault.

