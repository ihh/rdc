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
  item ("Compiler notes"). (Replaced on 2026-12-03: a light's brightness
  and the ambient level may now follow a time function, so the sky cells,
  their site reactions and the square wave are gone; windows in the outer
  walls and the paving and grass open to the sky give light that follows
  a clipped sinusoid, `daylight`. See the README's Pipeline section.)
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

### Combat between characters (requested during step 5)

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
fight only snakes so far. (Built since: see "Hands, classes, pushable
crafting (built, with deviations)" below; the victim's turn to face its
attacker since "Restored with the code lowering".)

### Additions during the build (requested 2026-11-30)

- **Factions.** Characters carry a faction bit (2 factions). Uncontrolled
  characters attack, now and then, only characters of the other faction
  they face; berserk uncontrolled characters attack either faction. The
  player can attack anyone. Factions do not change the hit chance, guilds
  or doors. The "different faction" test is written so that the derived
  keys or a small raw key handle it.
- **Rage by faction.** The chance that a damaging hit makes an unbuffed
  victim berserk depends on factions: 0.8 from an attacker of the
  victim's own faction, 0.2 (a named parameter) from the other faction.
  The independent 0.8 chance of turning the victim to face the attacker
  is the same for either.
- **Doors push.** A runner passing through an unlocked door also gets an
  impulse to keep going forward, as if the closing door pushed it on (it
  swaps with the door and takes the impulse). If the way ahead is blocked
  the impulse is spent, the runner stays in the doorway, and the door
  waits to snap back.
- **Rope, redesigned.** The held object is held rope,
  `held_rope(Place, Tension)`, Place end or middle. Picking up rope always
  moves the runner onto the rope's cell; dropping always means stepping
  away. A runner may stand in the middle of a rope: both neighbors' ports
  point at it. At an end, a step onto floor lays a unit as before.
  Dropping (rotating the hand holding rope, or a step off the rope from
  the middle) leaves a unit with both ports null in the runner's old cell,
  which the neighbors pointing at it link to. Sliding: a step into a
  partner unit's cell swaps the runner and the unit. This supersedes the
  earlier rule that picking up a middle unit unties the runner.
- **Buff and hands as three independent fields** (requested after the
  build). The runner's buff, dominant hand and non-dominant hand are a
  product in cell/1, not one joint field of legal triples. Each field's
  value set keeps its own restrictions (dominant-only and
  non-dominant-only objects; berserker and poisoned are values of the
  non-dominant hand only, absent from the buff field). The reactions keep
  the cross-field constraints: gaining a debuff clears the buff and
  replaces the non-dominant object; nothing grants a buff while a debuff
  is held; picking up rope requires no rope already held. Illegal
  combinations become unreachable states. Attack and defense stay sums of
  one-field lookups, now on three fields.
  **Built since: see "Restored with the code lowering" below.** At the
  time it was not built, for this reason: the built kit is
  already a product, `k(Class, Dominant, Off)`, with every status in the
  off hand (16 values); the joint-field versions are gone (see the size
  notes below). A separate buff field (none and 5 buffs) beside an off
  hand of 11 values (none, 4 objects, 4 held-rope values, berserk,
  poisoned) is 66 combinations where the built off hand has 16, so the
  runner goes from 196,608 states to about 811,000. A probe that gave the
  off hand 66 values (riders and boarding unchanged) measured 945,280
  states in 25 bits, 3,456 cases and 9,363,576 table bytes; the native
  compiler built it cold in 301 s (2.25 GB resident), against 330,880
  states, 3,758,344 bytes and 167 s (964 MB) for the built model, and the
  browser's compiler ran out of its 1 GB stack at 155 s (1.77 GB
  resident). Making room would take about 2 bits out of the runner
  elsewhere (levels, factions, the shoved poses or hit points).
- **A pushable bag** (requested after the build). "You can have a
  backpack, you just have to push it around with you." A bag is a
  pushable cell: it takes impulses as a crate does, carries its contents
  with it and does not go through pipes. It holds up to 6 inventory
  objects in slot fields, `bag(S1, ..., S6, Imp)`, each an object or
  none. It is a queue: facing it, rotating an empty hand takes S1 and the
  rest shift up (S6 := none); rotating a hand that holds an object puts
  it in the first empty slot, so taking and putting back cycles through
  the contents. Rotate-all treats the bag the same way. The take rule
  keys on the hand and S1; the put rule keys on how full the bag is (an
  empty-or-not test on each slot), and the filled slots are copies.
  Debuffs and held rope do not go in. A bag in fire burns with its
  contents; pushing works through the impulse rules (crafting onto other
  pushables only if it falls out). A bag or two go in the level and in
  the scripted test. States stay at 64 bits or under.
  **Built since: see "Restored with the code lowering" below.** At the
  time it was not built, for this reason: six slots
  of 16 values (15 objects a hand can hold, or none) with an impulse are
  16^6 x 5, about 84 million states, where the compiler enumerates every
  legal state and has run out of room at about 500,000. A bag of three
  slots (20,480 states) or two (1,280) written as a kind of its own was a
  17th top-level alternative and ran the native compiler out of its 1 GB
  stack, in both cases at the same point (linking units, 427 s,
  1.7 GB resident); as a fixture, `fixed(bag(S1, S2, M))`, its codes made
  the fixture field's radix 81,857 (4,054 without it), and the rule that
  passes an impulse between fixtures went over the case budget
  (1,309,712 entries). Either attempt is a model of about 40 lines (take
  from S1, put at the first empty slot per fill, push, impulse in and
  out, wind, fire) kept out of the build; see spec/pipeline-next.md,
  "Compiler notes". Making room would mean freeing a top-level
  alternative (folding the lone head in a pipe, `ph`, into `pp`, say) or
  a compiler that gives a nested product dense codes.

### Hands, classes, pushable crafting (built, with deviations)

Built in one batch on 2026-11-30, with the additions above, after the
compiler round that copies joint fields and keys key-driven pair rules by
classes (main 505b5b8). What was chosen, and where it differs from the
request:

- **The budget.** As requested, a runner would be its class, buff and two
  hands of about 18 objects each, times 8 hit points, 4 facings, 5
  impulses, 4 levels and 2 factions: about 3.5 million states on foot,
  where the browser's compiler builds a few hundred thousand. Five
  reductions bring Pipeline to 330,880 states:
  - **4 hit points**, not 8. Damage is halved to match: a flame costs 2
    (fire resistance 1), plasma, a bite, an arrow and a blow 1; burning
    and poison bleed at half the old chances, so they kill as often.
  - **The impulse is in the pose.** The runner's pose is the direction it
    faces, or D + 10 while it is shoved toward D; a shoved runner lands
    facing D, so its old facing is lost (kit, hit points, level and
    faction are untouched). A separate impulse field of 5 values beside
    the facing made the runner two and a half times as large. The walking
    rules do not test the pose (reading it made every walking table eight
    times as large), so an arrow held during a shove steers the runner.
  - **Each object goes in one hand** (`hand_of/2`): weapons, tools,
    buckets and the coil in the dominant hand; the shield, the copper key,
    food, the lock-pick set and held rope in the off hand. g puts an
    object in front into the hand it belongs in (putting that hand's
    object down); with bare floor in front it puts down the dominant
    hand's object, or, with that hand empty, the off hand's. d and o swap
    one hand with the cell in front.
  - **Every status lives in the off hand**, not only berserker rage and
    poison: strength, fire resistance, invisibility, speed and burning
    too, so a runner holds a shield or a buff, not both. A status that
    arrives with something used up (a potion drunk from the floor, a
    particle of poison gas) puts the off hand's object down where that
    thing was; one that does not (a flame's burning, a blow's rage)
    destroys it. Held rope is let go.
  - **Fewer things carried.** Potions are not carried (q drinks the one
    in front; the request's carried healing and unidentified potions are
    left out), nor bombs, nor the ranger's poisoned quiver (so there are
    no darts); only the copper key is carried, the brass and iron keys
    being pushables (`brass_key`, `iron_key`), as the request allows
    where no puzzle needs a key in a pipe.
- **The kit.** A runner is `me(k(Class, Dominant, Off), HP, Pose, Level,
  Faction)`. `k/3` is a product of three fields, so a rule that reads the
  off hand alone (the status) keys on its 16 values: one field of legal
  (class, dominant, off) tuples was keyed whole (672 values) by every rule
  that read the status, and the tables were 7 MB. Class objects are
  therefore not tied to their class in the states (a thief could hold a
  sword); the rules that pick objects up keep them to their class
  (`usable_as/3`). Rules name the kit's parts in their patterns and test
  constants in their bodies (`Kc1 == pickaxe`): a constant in a runner's
  pattern made the game layer's key analysis enumerate a state per
  combination of them (196,608 states, minutes).
- **Snakes have no faction**; they bite any runner, as before.
- **Objects.** Dominant hand: pick-axe, stick, torch, full and empty
  bucket, coil, sword (fighter), bow (fighter), quiver (ranger), dagger
  (thief, magic user), wand (magic user). Off hand: shield, copper key,
  food, lock-pick set (thief), held rope (`held_end_loose`,
  `held_end_taut`, `held_middle_loose`, `held_middle_taut`: atoms, `held/3`;
  a term `held_rope(P, T)` made the field's codes sparse). A ranger
  picking up a bow holds a quiver. An object of another class is an
  obstacle to the runner, not a pushable (a pushable `obj(O)` inside
  `imp(K, D)` made the fixture field's codes run to 31,188). Removed: the
  match, the flask of oil, the fire quiver and fire arrows, scrolls as
  objects, the keys of four colors, potions as carried objects, the bomb,
  the `full_objects/0` switch.
- **Food** lies as `fixed(food(K))`, K apple, bread or feast, and is the
  one object `food` once picked up (+1 half the time, +2 a quarter,
  nothing a quarter, eaten with u when the dominant hand is empty); food
  put down lies as bread. Snakes swallow it.
- **Potions** lie as light pushables (`strength_potion` and the like:
  atoms, for the same reason as the held rope). q drinks the potion in
  front with its own effect: strength (rage half the time), fire
  resistance (rage a third of the time), invisibility, speed, healing
  (every hit point, poison cured two times in three), an unidentified
  potion (strength, fire resistance, invisibility, speed or poison, a
  fifth each).
- **Pushables and crafting.** Light pushables (potions, herbs, scrolls,
  coins, jewels, the brass and iron keys) are pushed by any runner;
  barrels, crates, blocks and pulleys only by a strong one. A crafting
  reaction is a pair reaction of a pushable carrying an impulse and what
  it meets (`crafts/2`, which keeps it out of the passing rules): a potion
  onto a potion mixes (healing and strength make speed, strength and fire
  resistance invisibility, anything else an unidentified potion);
  treasure into a guild adds credit; a pushed key into its door toggles
  the lock. A magic user's full bucket on a herb brews healing (half the
  time), strength or fire resistance. A magic user reads a scroll in front
  with q: it becomes a flame heading the way the runner faces (the
  request gave scrolls no effect). Treasure gemstones are `jewel` (`gem`
  is the level's scoring gem).
- **Classes and levels.** Class bonuses +2 fighter, +1 ranger, 0 thief, -1
  magic user; level +1 a level above 1. The thief's lock-pick set opens
  any locked door 7 times in 10; the wand fires a ray (used up one shot in
  twenty); the dagger is a blade (+1). Four characters join: runner (a
  thief), fighter, ranger, magic_user.
- **Treasure and guilds** as proposed: `guild(Class, Credit)`, credit up
  to 8; coins add 1, jewels 4; level 2 costs 2, level 3 costs 4, level 4
  costs 6. A runner of the guild's class walking into it with credit
  enough goes up a level and stays put; the credit waits in the guild.
- **Doors** as requested: `door(Kind, State)`, State locked, unlocked or
  `back(D)` (swung aside; its frame lies toward D). Walking into a locked
  door with the copper key unlocks it and keeps the key; u with the
  dominant hand empty locks or unlocks the copper door in front. A runner
  walking into an unlocked door swaps with it and takes an impulse onward;
  the door swings back once its frame is bare floor; blocked, the runner
  stands in the doorway and the door waits. A runner holding rope does not
  pass doors. Snakes smash unlocked and swung doors and stall at locked
  ones.
- **Rope** as redesigned, with these choices. The coil goes in the
  dominant hand, held rope in the off hand, so a coil pays out while rope
  is held. Picking up takes o or g; whatever the off hand held is put
  down in the cell the runner leaves. Ports keep their meaning (in toward
  the tied end, out toward the runner). A dropped unit's null ports are
  linked by the neighbors that point at it; a unit laid at an end has its
  out port toward the runner, and turns itself around when the neighbor
  behind points at it with an in port (four link rules). Sliding keeps
  the slot of the unit's port that pointed at the runner. A runner
  holding rope is not shoved and lets go entering a pipe; tension swaps
  with every unit that points at it; hauling acts on a runner holding an
  end.
- **Combat.** P(hit) = 1 / (1 + exp(-(A - D))): A = class + level +
  weapon (dominant hand) + status, D = class + level + shield or status
  (off hand), less the victim's facing penalty (1 a quarter turn off, 2
  with its back turned, 0 while shoved); each is a sum of one-field
  lookups (`attack/5`, `defense/4`) and the derived keys key the fights on
  the sums. Terrain counts earth (the runner does not know its ground). A
  blow costs a hit point (or kills at one) and rages a victim with no
  status, 0.8 from its own faction and 0.2 from the other
  (`berserk_chance/2`). **The victim does not turn to face its attacker:**
  with its pose in the fight's key beside its off hand and hit points the
  tabulation went past the compiler's budget for one clause. Uncontrolled
  runners attack the runner they face at 0.3 a second when it is of the
  other faction and at 1 a second when berserk (either faction); the
  attacker's rage and the factions' difference enter as arithmetic on
  lookups (`struck_rates/7`), so the fight keys on them. The fight is
  written once for each of the victim's hit points (one clause for all
  of them went past the compile budget). Snakes bite with the defense
  sum, without the facing penalty or rage. Arrows now hit runners (a hit
  point, half the time).
- **The player's blow** with u against a runner is key-driven
  (`pressed(use, P * Q, R)`, one clause per victim's hit points, as the
  uncontrolled attacks), switched on (`keyed_fight/0`) once main's game
  layer copied joint fields through; it added 16 cases and about 0.5 MB
  of tables. The game layer does not list every runner key (o is
  missing, and u lists only the blows); see spec/pipeline-next.md,
  "Compiler notes".
- **Drawing.** The runner's icons read hit points, pose, level and faction
  only: the body is colored by level, a pointer shows the facing (a
  doubled one while shoved), a red dot marks faction 1, and pips the hit
  points. The class tints the runner's cell (`color/2`) and the status is
  a glow (`light/4`); a held torch glows. Guilds show their credit as pips.
- **The level** keeps its route. The strength potions lie by the crate and
  are drunk in place; the key is the copper key and the door a copper
  door; the match is a torch; the bow and quiver stay. A straight
  segment across a rider's way now bounces it (its heading stays along
  its segment's axis, which keeps the riders' states to 16 per kit), so
  the pipe from the chamber no longer carries the runner into the start
  room: it climbs to the segment laid across under the room and comes
  back. New: a fighter of the other faction in the start room's
  south-west corner (facing the wall), the thieves' guild with coins and
  a jewel in the vault, an apple and a feast, and a scroll in the
  chamber.
- **Size.** 330,880 states in 22 bits, 3,375 cases (1,933 units), 3,758,344
  table bytes, worst case 21,329 instructions an attempt. The native
  compiler builds it cold in 167 s (964 MB resident); the browser's
  compiler under Node in about 177 s (1.74 GB resident), and
  `node tests/test_web_compiler.mjs --all` passes. Earlier versions: the
  kit as one joint field, 309,104 states and 7,279,672 table bytes, took
  755 s and 7 GB natively and did not fit the browser.

### Restored with the code lowering (built 2026-12-02)

The compiler round of main 816a07e lowers to code the clauses whose
tables grow with the fields they read, and no longer lists the legal
states, so the model asks for it (`compile_option(lower(auto)).`) and
several deviations above are undone. Built in steps, each measured
separately (native: wall time and peak resident memory, with
`swipl --stack-limit=2g`, though the final model also fits the default
1 GB limit; browser: the viewer's compiler under Node, one
machine with other compiles alongside):

| Step | States | Table bytes | Native | Browser | Worst case | Mean attempt (worst seen) |
|---|---:|---:|---:|---:|---:|---:|
| before (main) | 330,880 | 3,758,344 | 167 s, 964 MB | 177 s, 1.74 GB | 21,329 | 1,687 to 1,957 (2,215) |
| 1. buff field, 8 hit points, facing | 1,879,168 | 3,747,208 | 725 s, 1.41 GB | 668 s, 1.32 GB | 103,285 | 1,466 to 1,627 (1,825) |
| 2. and the six-slot bag | 85,765,249 | 3,871,968 | 908 s, 1.59 GB | 687 s, 1.45 GB | 103,344 | not measured |
| 5. and the carried objects | 570,007,538 | 4,127,960 | 990 s, 1.55 GB | 878 s, 1.43 GB | 103,461 | not measured |
| 5. and the impulse field (built) | 573,878,258 | 4,158,800 | 821 s, 1.66 GB | 735 s, 1.53 GB | 70,524 | 1,437 to 1,775 (2,607) |

(Means from `tests/perf.mjs`, N = 64, two windows a scenario; the last
row is measured after the merge of the kernel that attempts clocked cells
at the sum of their direction bounds. Step 3, the victim turning to face its attacker, and step 4, hit points
back to 8, were built with step 1; step 6, the palette, adds no states.
The worst case is the certificate's count of the costliest unit of code,
the fights between runners, 96 paths in the arm that reads both kits.)

- **A separate buff field.** The kit is `k(Class, Dominant, Off, Buff)`,
  four fields of a product. The buff is none, strength, fire resistance,
  invisibility, speed or burning; the off hand holds objects, held rope,
  and the two debuffs, berserker rage and poison. Catching a debuff clears
  the buff and displaces the off hand's object: into the cell freed by the
  particle used up in the same reaction (poison gas, a dart, a potion drunk
  from the floor), otherwise destroyed. Nothing grants a buff while a debuff
  is held (a buff potion is drunk for nothing). A flame sets the runner
  burning in place of its buff and leaves the off hand alone; a puddle puts
  burning out. A burning and poisoned runner bleeds at the sum of the two
  chances. Riders carry no buff, and boarding drops it. A buffed runner
  takes objects into its off hand; a debuffed one does not.
- **Hit points back to 8, with the original damage**: a flame 3 (fire
  resistance 1), plasma 2 (fire resistance 1, and no outright kill), a
  bite, an arrow and a blow 2, a berserker one less for each; burning and
  poison bleed at 0.16 and 0.08 a beat. The fights between runners are one
  clause for all hit points (lowered to code), no longer one per value.
- **The victim turns to face its attacker** with chance 0.8 on a blow that
  lands, independently of the rage roll (0.8 from its own faction, 0.2
  from the other); the facing penalties (-1 a quarter turn away, -2 with
  its back turned) are as before. A berserk victim's rage is unchanged.
- **The six-slot bag**, as requested and as the compiler's probe wrote it:
  `bag(S1, ..., S6, M)`, a top-level kind whose `cell/1` clause is six
  independent one-slot goals and an impulse. Any runner pushes it (it
  carries its contents, takes and passes impulses by mass, wind pushes it,
  it does not go into pipes, a moving bag shoves a runner as a crate
  does); facing it, d takes S1 into an empty dominant hand, o into an empty
  off hand, g into whichever hand the object belongs in, and the rest move
  up; a held object goes into the first empty slot. Debuffs and held rope
  do not go in, and a runner takes out only what its class may hold. Fire
  burns it with its contents (`fire(bag)`), a bomb's blast (plasma next to
  it) destroys it at once, a snake stalls at it, projectiles bounce off
  it, riders bounce off it, thrown objects land before it. Its icon draws
  the object in S1 small and a pip per object held, a sum of one-slot
  lookups. The level has an empty bag in the start room and one holding a
  stick and food in the chamber. Deviation: the take and put rules test
  the earlier slots as `S \== none`, not `storable/1` (with a helper the
  put clause with four tested slots passed the compile's inference
  budget, see spec/pipeline-next.md).
- **Carried objects restored**: the bomb (dominant hand; thrown, it lies
  where it lands; a torch used on it, or fire next to it, sets it off as a
  burst of plasma, which sets off bombs next to it), the ranger's poisoned
  quiver (dominant hand; f fires darts, a projectile kind beside the ray,
  which poison a runner they hit as often as an arrow wounds, the dart
  used up and the off hand's object put down where it was), the potion of
  healing and the unidentified potion (off hand: o or g picks up a potion
  in front, healing stays healing and any other is unidentified; u with
  the dominant hand empty drinks it), and the brass and iron keys (off
  hand, each opening its own kind of door, walking in or with u, as the
  copper key does; they are no longer pushables, and the pushed-key
  crafting rule is gone). q still drinks a potion lying in front.
- **The impulse field**: a runner is `me(Kit, HP, Facing, Level, Faction,
  Impulse)`, the impulse none or a direction, in place of the pose that
  held D + 10 while shoved. A shoved runner keeps its facing and lands
  still facing as it did; a door it walks through faces it the way it
  goes and gives it the impulse. The walking rules copy the impulse, so
  an arrow held while shoved still steers the runner.
- **The palette** (spec/rate-budget.md, recommendation 2): `palette/1`
  lists fixtures, floor, ground, liquids, gases, potions and objects, and
  no runner, snake, rider or flame; `tool_for(floor, brush)` declares
  tools by state so that a terminal playing a character has none.

Remaining deviations, and why:

- **Class objects of another class are obstacles, not pushables.** As a
  pushable, `obj(O)` inside `imp(K, D)` gave the fixture field 31,318
  codes (a nested union in a union); 48 clauses keyed on a fixture were
  lowered to code with 61 paths each (20,536 paths in all, against 2,996
  without), planning the units took 260 s instead of 28 s, and the code
  stage ran out of the native 2 GB stack. Dense codes for a nested union,
  or the lying class objects written as atoms of their own, would make
  room.
- **Snakes have no faction.** Not attempted in this round: it adds a field
  to every head pattern (hd, lh and ph) and a key to the bite; the snake
  still bites any runner.
- **The other inventory items of the design** stay out: the match, the
  flask of oil, the fire quiver and fire arrows, scrolls as carried
  objects and the keys of four colors were superseded by the hands design
  (torches, three door kinds), and the treasure and herbs are pushables by
  design.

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

