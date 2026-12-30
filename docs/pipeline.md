# Pipeline

> **Work in progress.** Pipeline is a reimplementation, as a cellular automaton,
> of [Pipeline](https://en.wikipedia.org/wiki/Pipeline_(video_game)), a BBC
> Micro game, meant as a world for trainable reinforcement-learning agents. It
> has one hand-made level, its rules still change, and the agent side is not
> connected yet: it declares no `drive/3` or `reward/2`, so the trainer cannot
> use it.

This page is a build log as much as a reference: each part describes the game
as it stood when that part was written, and later parts supersede earlier ones.
The design notes are [pipeline-snake](../spec/pipeline-snake.md),
[pipeline-next](../spec/pipeline-next.md) and
[pipeline-queue](../spec/pipeline-queue.md).
[Play it](https://ihh.github.io/rdc/viewer/?model=pipeline).

`models/games/pipeline.pl` ports Pipeline, a BBC Micro game, to local
reactions, and adds a second character, a snake (`spec/pipeline-snake.md`).
The runner collects gems in rooms joined by pipes, on a clock of 6 steps a
second. Arrows step or turn it; g rotates its inventory (2 slots by
default, `inv_size/1`) with the cell in front, t throws the first object,
and u uses it. The objects are keys, potions and food (see the hit points
below), wrenches that turn a straight pipe,
pick-axes that break a wall, full buckets that put out a flame or a fire
and are then empty, empty buckets that fill at a puddle or a drain, and
matches that light a flammable fixture or start a flame on bare floor.
Wrenches, pick-axes and matches are used up when they work, and a thrown
object acts on whatever it lands in front of. Uses fail with `odds/2`: a
match 3 times in 10 (used up all the same), a pick-axe 2 in 10 and a
wrench 1 in 10 (both kept). The two outcomes are two reactions at the
key's rate times each chance. A kept object that fails leaves the runner
in a fumbling state for a moment, because an outcome that changes nothing
is not an event and would not cost the beat. Wooden walls, crates and
barrels burn: a flame or a fire next to one lights it, and it burns out to
floor after about two seconds (its own clock), lighting its flammable
neighbors and opening a way through. Drains are wall cells that put
puddles down on the floor beside them and soak them up again; a flame goes
out in a puddle. Barrels, crates and stone blocks weigh 1, 2 and 4, and an
impulse that meets another pushable object passes on to it with chance
p = min(1, 2 m1/(m1 + m2)) (1 - mu), mu = 0.1, as two reactions at rates
r p and r (1 - p): a crate moves a barrel 9 times in 10, a barrel moves a
stone block 9 times in 25.

A player in a pipe is `pp(Segment, Inventory, HP, Heading)` (a junction's
traversal state folded into the segment field) on a
faster clock. A straight segment passes the player on, lets it out onto
floor, or bounces it back. A junction tries left, then right, then ahead,
then back, a beat for each attempt, and turns only into a straight segment
aligned with the new heading, so a junction with no way out keeps its
player for good. Flames move forward and turn left when blocked. Traps are
local too: an eye in a wall sends a limited number of pulses along a wire,
a chain of wall cells that each point to the next, and a pulse that
reaches the gate cell shuts it with bars or opens it again.

The snake is a polymer: a chain of segments `sn(In, Out, L, W)` joined by
mutual bonds (`bond_dir/4`, drawn by `bond_style/2`; a fifth field, a
pulse, came later), each in port pointing
at the segment behind and each out port at the segment ahead, ending in a
head `hd(In, Mode, S, O)` (later with a wetness) whose in port points back at the last segment.
L is a stored unit (0 or 1), W a wet flag, S the head's stored length and
O the one object it carries. The snake moves only by the slithering-snake
move (no segment moves on its own): the head steps
into the cell ahead, which turns the cell it leaves into a segment (no
bond is carried, both ports are written in the step's two cells), and the
tail, the segment with a null in port, contracts a cell a beat by emptying
its cell and setting the next segment's in port to null. A step with S > 0
lays a segment holding a unit, and a tail holding one spends its beat
dropping it, so each unit grows the snake a cell. A moving head steps
forward on its own and turns with the side arrows; it picks an object up
by stepping onto it, scores gems, eats apples (4 units each) and opens
doors. Its body, spikes, a flame or a fire kill it; anything else stalls
it. A stalled head stays put while the tail contracts, and counts the beats
into S, one a beat up to 16 and then by doubling (an approximate counter)
up to 64, so S tracks the length absorbed with no signal from tail to
head. When the tail contracts into it the head is lone, `lh(Face, Mode, S,
O)`, a state with no port. A lone head steps on any arrow, laying the
tail, and regrows to S + 1 cells; with nothing stored it dies. It rides
pipes as a single cell, `ph(Segment, Traversal, S, O, Heading)`, and only
it throws and uses its object. A segment's W is dry, wet or burning. A dry
segment next to a flame, a fire or a burning segment catches at 6 a second
per burning neighbor and burns as a live segment, keeping its bonds: it
lights its dry neighbors and flammable fixtures, dries out against a wet
segment, goes out by itself at 0.5 a second, and flares into real fire,
`fixed(fire(snake))`, at 0.3 a second. The flare is a site reaction with
`release(home)`, so its partners' ports become null at once and the chain
splits (the head, which cannot hold a null in port, lets go on its next
beat and is lone). A step into a puddle lays a wet segment, which does not
burn. A head next to a fire or a burning segment dies, leaving a skull,
and keeps its bonds. The death throes follow (after the nematode game): a
segment whose out port points at a skull or a doomed cell, or is null (the
front of a headless piece), becomes doomed, `fixed(doom(0))`, at 60 a
second, so the doom ripples down to the tail; a doomed cell flickers red
and black through six phases of 0.04 s (`color/2` on a clock), bursts,
throws fragments onto the floor around it and becomes one, and fragments
wander and fade within a second or two. The snake joins as its own
character, `character(snake, lh(0, go, 3, none))`, spawned at the level's
`&`.

Everything that stays in place is a fixture, `fixed(K)`, and rules that
look at any neighbor list its kinds in small helpers, so the compiler
unfolds them into small tables instead of tabulating over all the state
codes; a rule that ignores its neighbor leaves it a free variable, one
case for every neighbor. A rule whose source state is a variable (a rule
written once for both riders, say) would make the game layer's per-state
tables key on whole states, so the pipe rules are written once for each
rider. The level is one hand-made 24×19 board with 7 gems. Gems are scored
on contact rather than carried, there is one key color, and there are no
lives. Before the snake and the new objects it compiled to 1,569 states in
about 20 s; with 7 object types, fire, water and the first snake (a one-way
chain of pointers) 11,440 states in about 175 s; with the snake as a
polymer 9,073 states in about 155 s, most of it spent merging the tables
of the runner's and the head's rules against the fixtures
(`lib/rd_units.pl`); with burning segments and the death throes 9,131
states and 637,208 table bytes in about 130 s. Pipeline runs on the Moore
world, so that projectiles can fly along all 8 directions, but everything
else keeps to the four orthogonal ones (`orth/1`, and `dir(D), orth(D)` in
rules that name no direction of their own); with the direction-set cases
and the pruning described in "Worlds and directions" that costs no cases
(1,496 before and after, 633,560 table bytes) and about 30 s of compile
time (164 s). Projectiles, `pj(Kind, Mode, A, T)`, are the one thing that
uses all 8 directions: a ray is a photon and a `bres` a line follower with
a two-step program (the 24 programs of `models/test/bresenham.pl`); both
fly at 12 cells a second, bounce off walls by the photon's stall and two
looks (a line follower blocked on an orthogonal step reflects at once),
put out a flame they fly into, wait beside players, and fall to the floor
at 0.5 a second, a mean flight of 2 s. They bring Pipeline to 9,259
states, 1,804 cases and 759,208 table bytes, compiled in about 234 s. A
bow and a quiver are objects: a runner holding both fires an arrow with f
(`key_repeat(fire, inf, inf)`, one arrow a press), a ray flying straight
the way it faces, and one arrow in ten uses up the quiver (two reactions
at the key's rate times 0.9 and 0.1). An arrow puts out a flame it flies
into. The snake cannot carry either, which keeps its states as they were:
11,157 states, 1,820 cases, 803,176 table bytes, about 255 s. Directed
castle walls, `fixed(dw(Kind, N))`, carry their outward normal N, any of
the 8 directions, in two kinds that differ in their look (an outer wall's
diagonal pieces are round buttresses, an inner wall's pointed corners). A
projectile or a moving snake head that meets one reflects in that one pair
reaction, with no stall and no looks: a heading X against the normal goes
to 2N + 4 - X (mod 8), the mirror at right angles to N, so head on it
reverses, and one along the normal reverses. A line follower's program is
mirrored whole, its turn negated. A snake head veers left or right on its
next step (two more head modes) or, sent back, stalls. With them Pipeline
has 12,389 states, 1,952 cases and 993,456 table bytes, compiled in
about 332 s.

The board is dim (`ambient_light(0.25)`) and some things glow (`light/3`,
`light/4`): a lamp fixture gives a steady warm light with a slight flicker,
fire and flames a bright red one that flickers hard, snake segments a pale
blue glow a cell around and a snake's head a bluish white one two cells
around (one cell when the snake is short), and walls and rock a very
faint green. The hand-made level has, off its scripted route, three
lamps, a drain, a puddle, a wooden wall over the gem pocket, a barrel, a
stone block, a bow, a quiver, a match, an empty bucket, castle walls along
the hall and a vent of flammable fumes. By day, light comes in through
windows in the start room's north and west walls and the vault's east
wall, and from the paving at the head of the hall and the grass by its
puddle, which are open to the sky.

Gases are the 16th top-level kind, `gas(K)` (the runner no longer waits
for a pushed crate to move and follows it, which made room: it stays put
and steps into the gap on its next beat). Each kind
declares `gaseous(K, Birth, Death, Diffuse, Mass)`: a particle walks onto
floor neighbors at Diffuse per bond, puts a copy onto a floor neighbor at
Birth per bond and vanishes at Death, which outweighs four births, so a
puff billows and dies away. Kinds in `passes_gas/1` swap with other gases
at Diffuse min(1, M1/M2). The kinds are steam (from a flame going out in a
puddle, or a fire boiling one), a dense and a light poison gas, flammable
fumes (from vents), venom (a snake's breath, poisonous and flammable) and
plasma: flammable gas next to anything burning catches at 40 a second per
bond and becomes plasma, which lives 1/20 s, lights what is next to it
(so a cloud goes up at once), and hurts or kills. Everything passes
through a gas or scatters it: the runner swaps places with it, a crate, a
thrown object, a projectile, a snake's head and a flame scatter it.

Runners have hit points and one buff or debuff,
`me(Inv, HP, Buff, Face)`: 8 hit points and none, strength, fire
resistance, berserker, invisibility, poisoned, sedated or burning.
Strength replaces the old push count: it wears off at a push with chance
0.1, 0.2 or 0.4 by the mass pushed, and with chance 0.01 a beat. Entering
a pipe takes the buff away (`pp/4` carries the hit points; its first
field folds a junction's traversal state into the segment, which keeps
the runner's codes to 22 bits). The runner
acts on its clock, so what happens over time happens on its beats: a step
carries the beat's chances (burning costs a hit point one beat in six,
poison one in twelve), and a runner standing still gets the same chances
at its pace through tick reactions. Spikes and walking into a fire kill
outright; a flame costs 3 hit points and sets the runner burning (fire
resistance: 1 and no burning; a berserker takes one less); plasma next to
the runner costs 2 at 6 a second per bond and kills outright at 1 a
second; poison gas and venom poison. Potions are used with u: strength,
fire resistance, berserker, health (every hit point), an antidote (cures
poison; left out again when rope came, see below) and an unknown potion (one of seven effects, each with chance
1/7, invisibility, poison and sedation among them); an apple restores a
hit point. Meat, a potion of invisibility and a secret poison were built
too (18 objects in 5-bit slots) and then left out, which takes the slots
to 4 bits: the browser's compiler could not write the larger tables. A berserker's pick-axe never fails, eyes do not see an invisible
runner (drawn faint), and a sedated runner's clock runs at half pace (taps
stay latched 0.4 s, `key_latch/2`, so its slow beat takes them). Hit
points are drawn as pips over the runner and the buff tints it:
`gain/2` credits only the source's terminal, and most damage comes from
the other cell's side, so no meter could track them. With the hit points
the runner has about 65,000 states on foot, and the objects it holds are
no longer drawn on it, since the compiler works out a character's keys
from one state per combination of the fields its icons read.

Snakes carry what they did (keys and tools); a head with a body deals
with an object ahead in place, on a beat, then steps on: it swallows
potions and food and destroys any other object it cannot carry. Every
potion wets the head, `hd(In, Mode, S, O, Wet)` (dry or wet; a lone head
is always dry); food, health and the protections (fire resistance,
berserker, invisibility, an antidote) add stored units. A wet head lays
wet segments and dries with chance 0.2 a step, and fire next to a wet
head dries it instead of killing it. Holding b breathes venom (a moving
head waits while it does). Now and then (once a second) the
segment ahead of the tail takes up a pulse (a field of `sn/5`), which each
segment passes on with chance 0.5; a head with nothing stored that
receives one gains a tail-proximity point (S = -1, -2, in the stored-length
field), losing one with chance 0.01 a step. A point restarts the head's
clock and costs it half a beat on average, so the segment that passed
the pulse takes a unit in return half the time and the tail pauses a beat
for it (so the length wanders by a few cells). A snake holding a point is
short: 0.98 of the beats at 4 or 5 cells, none at 8 or more. A short snake cannot
breathe venom, its head lights one cell, and it pushes and bites less: a
snake that is not short pushes any pushable object (0.8 a beat) and bites
a runner in front (2 hit points, 0.5 a beat). A pick-axe cuts a snake: the
cut segment is gone, the partner behind it does the death throes (its out
port points at floor) and the one ahead becomes a tail (an in port
pointing at floor is nulled), so the snake splits as a flare splits it.

Rope is a top-level kind of its own, `rope(Kind, In, Out, Tension)`, a polymer
on all 8 directions (the pair `r`), and a pushed object in motion became a
fixture, `fixed(imp(K, D))`, so the top-level kinds stay 16 (bond ports
must be fields of a top-level alternative, so rope could not be a
fixture). A coil of rope is an object (it takes the antidote's place). The runner gains a fifth field, its
tie: none, or the tension (loose or taut) of one more unit of rope held in
the runner itself. u with a coil in the first slot steps the runner back a
cell and leaves a unit whose in port points at what it faced: a crate or a
stone block holds it, anything else lets go. The last unit's out port
points at the runner, which has no port; a tied runner's step lays a unit
in the cell it leaves (in port null), which the previous last unit, still
pointing at that cell, links to at 300 a second. Only a loose runner
steps: the unit laid takes its loose tension and the runner becomes taut,
one unit of extension, so a taut runner cannot make taut rope. A taut
runner with a coil in its first slot pays it out at once (the coil is used
up and it is loose again: one more loose unit). Tensions swap along the
rope and with the runner at 30 a second. A taut unit takes up its
extension by hauling a taut runner back into its cell (12 a second), by
pulling the crate or block tied at its in port into its cell (12 divided
by the mass), or by fraying at a free end (6 a second); each removes one
unit and one unit of extension, so the loose units, the runner's own
counted, stay as many as they were. Loose units inside the rope wriggle
(carrying their bonds), taut ones move only to straighten, and units at an
end keep still (an end's partner, a runner or an object, does not point
back, and a carry would drop it). A taut unit bent through a right angle
around a wall, rock, castle wall or wooden wall at the inside of the bend
snaps; a tied runner that walks into a pulley (a heavy pushable object
that cannot be tied) changes places with it and threads the rope through
it, a sheave, which never snaps, hauls or wriggles. Fire next to a unit
burns it through at once (and the fire runs along the rope), a pick-axe in
hand and an arrow cut it, and a snake's head breaks through loose rope and
bunches (stalls) at taut rope or a sheave. Ports let go (become null) of
floor, a snake's segment, fixtures, untied runners and units that do not
point back; listing every kind of cell instead made some 500 cases.

The objects were revised (spec/pipeline-queue.md, "Objects, buffs and
combat (built)"). The full list is 25 objects in 5-bit slots; with them
Pipeline had 638,355 states, which the native compiler built in 199 s and
the browser's compiler could not (it ran out of its 1 GB stack), so 15 are
carried in 4-bit slots: the red key, potions of strength, fire
resistance, healing and an unknown potion, food, the pick-axe (which turns
pipes now; the wrench is gone), sword, shield, full and empty buckets, a
match, a bow, a quiver and a coil. The other ten (three more key colors,
stick, torch, flask of oil, fire quiver, bomb, two scrolls) keep their
rules behind `full_objects/0`. A runner has one buff at a time, so a
potion's side effect replaces its main effect (strength is berserker rage
half the time; fire resistance is speed or rage a third of the time each;
healing cures poison two times in three; the unknown potion is
invisibility or poison). Speed is a buff that halves the clock's delay;
a poisoned, burning or berserk runner cannot enter a pipe. Fights resolve
as P(hit) = 1/(1 + exp(-(A - D))) over helper sums of attack and defense
bonuses (weapon in the first slot, shield worn in the last, buffs; class
and level are not fields yet, so every runner counts as a thief of level
1): a runner cutting a snake, a lone head cutting with its mouth's weapon,
and a snake's bite. A weapon may break at a blow. A failed use spends the
beat with `reset_clock(home)` instead of a fumbling state. g facing a unit
inside a rope picks it up: the runner steps into its cell, the rope behind
holds the runner, the rope ahead lets go, and a loose unit becomes a coil.
With these, Pipeline has 247,261 states in 22 bits, 2,492 cases and
1,611,064 table bytes, compiled cold in 124 s natively and 129 s in the
browser's compiler under Node.

Snake segments are neck or body (`sn/6`). The head lays neck, which decays
to body from its tail end (0.25 a beat) and as tail-proximity pulses pass,
so a moving snake keeps a short, renewed neck, drawn brighter. Cutting a
neck segment leaves a doomed cell whose doom runs to the head as well as
the tail, and a head that runs into a neck dies. A head that runs into a
body segment splices, after the nematode game: in one pair reaction the
head moves into the segment's cell and takes its in port (joining the
body's tail side), and the cell it leaves becomes a neck segment pointing
diagonally at the body's head-side partner, which a second reaction
relinks. Segments may bond diagonally for this. Splicing into another
snake swaps the snakes' tails; crossing one's own body leaves a stable
loop. Where the partner lies straight ahead the join, and a push that
would keep the bonds, are both impossible, and the snake crashes.

Ground has a terrain: bare earth (`floor`) or `ground(T)`, paved, grass or
mud. Puddles carry the terrain under them (`puddle(T)`): on earth a puddle
soaks in and leaves mud, on grass it is mostly absorbed, on paving it
stays, and mud dries to grass or earth. The runner swaps places with the
ground it steps onto, so terrain it crosses shifts a cell back along its
path, and a step into grass or mud goes only 0.85 or 0.5 of the beats.
Making the runner carry its terrain took Pipeline to 445,519 states,
which the browser's compiler could not build; the snake, gases,
projectiles and flames keep to bare earth (spec/pipeline-queue.md,
"Terrain underfoot (built, with deviations)").

Days last 120 s and start at noon: two time bases, a sinusoid peaking
at noon (`sun`) and daylight, the sun clipped (`min(1, max(0, 3 * sun -
1))`, written out with `sinusoidal/3`), drive what changes with the time
of day. Daylight is full while the sun is above 2/3 and none while it is
below 1/3, with a smooth ramp between: 47 s of full day, 47 s of night,
and 13 s each of dawn and dusk. It drives the light that comes from what
is open to the sky: windows (`fixed(window)`, set in the outer walls,
solid and immovable, passing 0.8 of the light that crosses them) give
daylight five cells around, and paving, grass and puddles on them two cells
around, all with the brightness `daylight` (`light(fixed(window), 5,
'#a8a290', daylight)`). Bare earth (floor) and mud are not taken to be
open to the sky, since mud is what a puddle leaves on bare earth, by the
drain or anywhere indoors; grass that grows where such mud dries gives
daylight like any other. The light goes along rays like any other, so a
room is lit by day only through its windows and openings, and the
ambient level stays 0.25 by day and by night. Trees and bushes spread onto
fertile ground (not paving) faster by day than by night, following the
sun, mud grows bushes, and a blade cuts a tree into a stick and a bush
into a pushable herb. (Daylight used to come through sky cells, fixtures
in the rock that a square wave turned to day at dawn and to night at
dusk, because the ambient level and every light were constant; the sky,
its two site reactions and the square wave are gone.)

Wind is a gas with a heading, `gas(wind(D), _)`, puffed by fans and drifting
downwind; now and then it gives what is downwind an impulse: pushable
objects move, a loose rope unit goes taut, and an untied runner is shoved.
Runners are pushable: an impulse from wind, a moving object or a strong
runner turns a runner into a rider out of the pipes, `pp(shove, Inv, HP,
D)`, which goes a cell and lands on foot. With these, Pipeline has 257,091
states in 22 bits, 2,956 cases and 2,060,608 table bytes; the browser's
compiler builds it in 165 s at 1.39 GB resident, close to its limit (fire
arrows exist only when fire quivers are carried, which made the room).

With gases Pipeline has 12,798 states, 2,095 cases and 1,055,088 table
bytes (363 s); with hit points and buffs 272,174 states in 23 bits, 2,199
cases and 3,015,320 table bytes (578 s), then 249,070 in 22 bits (2,138
cases, 2,330,992 table bytes, 562 s) once the runner stopped following
pushed crates and the pipe rider's fields were folded; with the snake's
wetness 251,199 states, 2,176 cases, 2,720,144 table bytes (688 s); with
its senses 251,797 states, 2,245 cases, 2,866,720 table bytes (754 s);
and, so that the browser's compiler can write it, with three objects
fewer (4-bit slots, 20-bit codes) and objects ahead of a snake dealt with
in place, 181,198 states, 2,157 cases and 2,068,168 table bytes (802 s;
the times were taken with two or three compiles at once on a shared
machine; with the compiler round merged, 156 s). With rope, 312,762
states in 22 bits (the tie triples the runner on foot), 2,528 cases and
1,997,136 table bytes, compiled in 146 s. The antidote made way for the
coil, which keeps slots at 4 bits: with 16 objects in 5-bit slots (351,847
states) the browser's compiler built Pipeline but then ran out of memory
on a later model in the same instance of `tests/test_web_compiler.mjs
--all`
(spec/pipeline-snake.md, "Lights, gases, hit points
and snake senses (built)", which lists what the build changed from the
request; spec/pipeline-next.md, "Rope (built)" and "Compiler notes", the
compiler limits met on the way).
`tests/test_pipeline.mjs` checks each mechanism (the impulse and failure
odds over hundreds of trials, bunching against its counts, the snake's
bonds after every tick, the chain splitting where it burns; for rope, the
loose units conserved while a runner drags a crate, haul against pull
odds, snapping at corners and not through a pulley, threading, fraying,
burning, cutting and snakes) and plays the level through to the last gem.

Hands, classes and pushable crafting came next (spec/pipeline-queue.md,
"Hands, classes, pushable crafting (built, with deviations)"). A runner is
now `me(k(Class, Dominant, Off), HP, Pose, Level, Faction)`: a class
(fighter, ranger, thief, magic user), the two hands, 4 hit points, a pose
(the direction it faces, or D + 10 while it is shoved toward D), a level
from 1 to 4 and a faction, 0 or 1. Each object goes in one hand, and the
off hand also holds the runner's one buff or debuff, so catching a status
loses what that hand held (put down where a potion or a poison particle
was used up, destroyed otherwise). d and o swap a hand with the cell in
front, g rotates the cell in front through both, q drinks the potion in
front (a magic user reads a scroll into a flame), u uses the dominant
hand (or, with it empty, eats the food in the off hand or locks and
unlocks a door with the copper key). An object of another class is not
picked up; a ranger takes a bow as a quiver. Potions, herbs, scrolls,
coins, jewels and the brass and iron keys are light pushables any runner
pushes, and a pushable carrying an impulse crafts with what it meets:
potions mix, treasure credits its guild, a key toggles its door's lock. A
guild, `guild(Class, Credit)`, levels up a runner of its class that walks
in with credit enough. Doors are copper, brass or iron, locked or
unlocked; a runner walking through an unlocked one swaps with it and is
pushed on, and the door swings back into its frame once that is free.
Runners are pushed by an impulse held in their pose. Held rope (`held/3`:
at an end or in the middle, loose or taut) lets a runner stand in a
rope, slide along it and drop it by stepping away. Runners fight runners
by the logistic of attack less defense, sums of one-field lookups on the
kit and the level that the compiler keys on (derived keys), with the
victim's facing, and rage, 0.8 from its own faction and 0.2 from the
other; uncontrolled runners attack the other faction now and then, and
anyone when berserk. As requested the runner had about 3.5 million
states; four hit points, the impulse in the pose, one hand per object,
every status in the off hand and fewer objects carried bring Pipeline to
330,880 states in 22 bits, 3,375 cases and 3,758,344 table bytes; the
native compiler builds it cold in 167 s (964 MB resident), the browser's
compiler in about 177 s (1.74 GB resident under Node).

With the code lowering (`compile_option(lower(auto)).` in the model) most
of those cuts are undone (spec/pipeline-queue.md, "Restored with the code
lowering"). A runner is `me(k(Class, Dominant, Off, Buff), HP, Facing,
Level, Faction, Impulse)`: the buffs (strength, fire resistance,
invisibility, speed, burning) have a field of their own, and only the
debuffs, berserker rage and poison, live in the off hand, where catching
one clears the buff and displaces the hand's object; 8 hit points with
the original damage; a facing beside an impulse field, so a shoved runner
keeps its facing; a blow that lands turns its victim to face the attacker
with chance 0.8, independently of the rage roll. The bomb, the ranger's
poisoned quiver (darts that poison), the potions of healing and
unidentified potions and the brass and iron keys are carried again. A
pushable bag, `bag(S1, ..., S6, M)`, is a queue of six slots: facing it,
d, o and g take the first object into the hand it goes in or put the
held object into the first empty slot; fire burns it with its contents,
a bomb's blast destroys it. Pipeline has 573,878,258 states in 38 bits
(the bag's 84 million times the rest), 4,200 cases and 4,158,800 table
bytes; the native compiler builds it in about 820 s (1.66 GB resident
with a 2 GB stack limit; the default 1 GB also fits), the browser's
compiler in about 735 s (1.53 GB). The
fights between runners are units of code, which takes the certified
worst case to 70,524 instructions an attempt; measured attempts stay near
1,500. `palette/1` leaves characters, snakes, riders and flames out of
the painting tools, and `tool_for/2` gives a playing terminal none of
them (a runner gets tap to go, below).

Every kind of Pipeline cell has a short description (`describe/2`,
`describe/3`): what an object is for, which way a pipe segment runs (and
that crosswise it blocks a runner and bounces a rider back, and that a
pick-axe turns it), that a crate needs strength, a door's kind and lock, a
guild's class and credit, a bag's contents, and a runner's class, level,
hit points, what it holds and its buff, as an ally or a rival of the
runner asking. A magic user knows each potion lying on the floor, where
the others know healing and the rest only by color; a thief knows a
lock-pick set; another class's weapon says whose it is. The runner's
class, level, hit points, hands and buff are holes, so the table has 2,156
classes and 164 templates and compiles in 0.6 s. Walls, rock and what is
set in them block light, while bars, doors, crates, barrels, stone blocks,
trees and the guilds dim it (`transmits/2`); the rest is clear. The
level's light map, all 576 cells with its walls, rock, lamps, windows and
open ground lit, takes 0.15 ms a frame with each site's rays kept (1.0 ms
when every ray is traced again, 0.39 ms with the code before the rays were
kept; it was 0.34 ms with the sky window). Each class
has a figure of its own, from the icon sets the model already uses: a
fighter's helm, a ranger with a bow, a thief with a sack and a magic
user's hat, colored by level. With the class drawn, the runner's icons
read 5,120 combinations of fields, where they read 1,280; the icon table
in `model.json` grows from 1.5 to 4.0 MB (the whole file from 6.1 to
10.1 MB; the descriptions take 30 kB and the light shares 17 kB), and a native compile from 831 to
958 s of CPU.

A runner taps to go (`models/lib/goto.pl`): `tool_for/2` gives a runner
on foot the goto tool and nothing from the palette, and its route
(`walkable/1`) crosses only empty space and what diffuses aside: floor,
ground of every terrain, puddles and the thin gases (steam, fumes and
wind; not plasma, poison or venom). It never goes through a pipe and never
pushes anything, so a crate, a bag or a potion in the way is gone round,
and a cell reachable only through a pipe gets no route. The runner's
arrows move it orthogonally, so on the Moore world the route steps
orthogonally (`route/7`).

A player reported that the first room cannot be left: the pipe in its
floor is horizontal, so it will not take a runner from above. The top
segment lies across the way on purpose (from the chamber below, a rider
bounces off it), and the room's way out is the crate in its east wall,
which a strong runner pushes east into the hall; one push opens the gap.
The scripted route in `tests/test_pipeline.mjs` plays this and passes on
the current rules, so the room can be left, but nothing told a player
how. Now a runner in the first room is told once, two seconds in (a
terminal timer that calls `say/1` and remembers that it has), to push the
crate east once a potion has made it strong, and that the pipe lets it in
from above only after a pick-axe turns it. The descriptions of the pipe,
the crate and the potions say the same.
