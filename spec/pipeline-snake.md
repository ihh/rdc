# Pipeline: snakes, fire and water (design)

Additions to `models/games/pipeline.pl`, collected from the design
conversation. Everything stays a reaction between a cell and one neighbor.
The snake was first built as a chain of cells each pointing to the next
segment toward the head (as in `models/games/snake.pl`), one-way, with no
consistency check between neighbors; it has since been rebuilt as a bonded
polymer ("The snake as a polymer (built)" below). Parameters: N = 4, K = 2.

## What was built

Steps 1 to 4 of the order of work are in `models/games/pipeline.pl`, with
a scene for each mechanism in `tests/test_pipeline.mjs` ((m) to (u)). The
values proposed here are the ones used. Step 5, the level generator, is
not done, so the hand-made level has none of the new objects or fixtures
yet; it gained a spawn cell for the snake (`&`) and an apple.

| step | states | compile |
|---|---|---|
| before | 1,569 | 18 s |
| 1. objects, fire, water, masses, failures | 3,499 | 68 s |
| 2. the snake on foot | 8,395 | 128 s |
| 3. the lone head in pipes | 11,435 | 171 s |
| 4. burning snakes | 11,440 | 175 s |
| the snake as a polymer (replacing 2 to 4) | 9,073 | 155 s |
| burning segments and death throes | 9,131 | 130 s |
| the Moore world | 9,131 | 164 s |
| projectiles | 9,259 | 234 s |
| the bow and the quiver | 11,157 | 255 s |
| directed walls | 12,389 | 332 s |

Most of the compile time goes to merging the tables of the runner's and
the head's rules against the fixtures (`merge_group` in `lib/rd_units.pl`),
not to the number of states.

Where the build differs from the design, and why:

- **Doubling.** An outcome that leaves a cell unchanged is not an event,
  so "doubles with probability 1/S at each beat" cannot be a choice made
  at each beat. The stalled head doubles at a rate of 1/(S - 1) beats
  instead, which with the clock's one-beat delay waits S beats on average,
  the same mean.
- **Failures cost the beat** by a change of state: a kept object that fails
  leaves the runner in `fumble(Inv, Pushes, Face)` and a lone head in the
  `fumble` mode, for an instant, before the clock's delay runs again.
  An unchanged outcome would not count, and the key would simply be tried
  again. A thrown object that fails lands unused (or is gone, for a match).
- **Impulses** were built in step 1. A push that passes its impulse on to
  the next object leaves the runner where it was, its push not spent.
- **Fire.** A burning fixture is `fire(K)`, remembering K, so a full bucket
  leaves the wall or crate as it was. Fixtures light at 6 a second per
  bond and burn for about 2 seconds (gamma shape 10), so fire spreads along
  a wooden wall almost surely. A pick-axe also breaks wooden walls.
- **Water.** A flame goes out in a puddle, taking it. Walking into a puddle,
  or a crate sliding into one, splashes it away. Drains fill and soak at
  0.1 a second per bond each, so a drain's floor neighbor holds a puddle
  about half the time.

## The snake as a polymer (built)

A second character beside the runner, with its own spawn (`&`), chosen
when a terminal joins. It replaces the one-way chain of steps 2 to 4.

**States.** A segment is `sn(In, Out, L, W)`: In and Out are ports of the
bond pair `b`, each a direction or null, declared with `bond_dir/4`. In
points at the segment behind (toward the tail) and Out at the one ahead
(toward the head), so the two ports of every bond point at each other and
the viewer draws the chain (`bond_style/2`). L is a stored unit, 0 or 1,
and W is wet or dry. The head is `hd(In, Mode, S, O)`: its in port points
back at the last segment and it faces the other way, Mode is go or stall,
S its stored length (19 values: 0 to 16, then 32 and 64) and O its one
object. A lone head is `lh(Face, Mode, S, O)`, Mode go or fumble. A rider
in a pipe is `ph(Segment, Traversal, S, O, Heading)`, as before.

**Reptation.** A head steps on its beat into an empty cell (or a puddle,
gem, apple, object it can pick up, or door it has the key for). The cell
it leaves becomes a segment whose in port is the head's and whose out port
is the step's direction, and the head's in port points back at it: both
ports are written within the step's two cells, so no bond is carried. A
step with S > 0 lays a segment with L = 1 and takes a unit from S (in the
doubling range, S halves with chance 2/S, so the units laid average S).
The tail is the segment whose in port is null. On its beat a tail with
L = 0 contracts: a pair reaction with the segment its out port points at
empties the tail's cell and sets that segment's in port to null, so it is
the tail. A tail with L = 1 drops to L = 0 instead, so each unit holds the
tail back a beat and the snake grows a cell.

**Steering, death, objects.** A head steps forward on its own and turns
with a side arrow. Its own body, another snake, spikes, a flame or a fire
kill it; walls, rock, doors it cannot open, bars, crates, pipes and other
players stall it. It picks an object up by stepping onto it with an empty
mouth, scores gems and opens doors with its key. Only a lone head throws
(t) and uses (u) its object, with the same odds and failures as the
runner's.

**Apples** are fixtures, `fixed(apple)`, placed in the level (one in the
start room) and in test arenas. A head that steps onto one adds
`apple_units(4)` to S, up to 16 in the linear range.

**Bunching.** A stalled head stays put and counts its beats into S: one a
beat up to 16, then doubling at a rate of 1/(S - 1) beats up to 64, as in
step 2. The tail keeps contracting, and when it contracts into the stalled
head the head is lone, holding S. A lone head steps on any arrow, laying
the tail behind it, which costs a unit, so it regrows to S + 1 cells. With
S = 0 it dies on its next beat. Blocked, it turns to face the obstacle.
Only a lone head enters a pipe; it rides it as before and comes out lone.

**Fire.** Snake segments burn like any flammable cell. A dry segment next
to a flame or a burning cell catches at `ignite_rate/1` (6 a second) per
burning neighbor, and is then `fixed(fire(snake))`, the generic burning
state (no ports, no length), which burns out to floor after about 2
seconds and lights its own flammable neighbors. A full bucket puts it out,
leaving floor. The segment that caught releases its bonds in the same
event (release(home) in a pair reaction, best effort), so its partners'
ports become null at once; the head, which cannot hold a null in port, lets
go on its next beat. The part toward the head
gains a tail and goes on, and the part behind has a front whose out port
is null, a headless piece, which contracts from its tail until it is gone
(a segment with both ports null goes on its next beat). Fire usually runs
back through the headless piece as well, since its segments are not
clocked; the new tail of the head's part is clocked, and so rarely
catches before it contracts away. Wet segments do not burn. A head next to
a fire catches it and dies.

Where the build differs from the design, and why:

- **Releasing bonds.** The design had a segment catch fire by a site
  reaction with `tally/2` of its burning neighbors and `release/1` of its
  bonds, so that its partners' ports go null in the same event. The
  compiler does not run site reactions with clocks yet (`rdc.pl` rejects
  the combination), and every cell in Pipeline that acts on a beat is
  clocked. (Since then, site reactions run under the clocked kernel and
  release/1 works in pair reactions, best effort: a burning segment and a
  dying head release their bonds as they go, and only the head, which
  cannot hold a null in port, lets go of a port pointing at a fire on its
  next beat.)
- **The lone head is a state of its own.** The design made a lone head a
  head whose in port is null. A port is always a field of its own in the
  cell type, even where `cell/1` ties it to the facing, so a head with both
  a port and a facing held every combination: 15,761 states and 267 s to
  compile. With the lone head as `lh(Face, Mode, S, O)`, which has no port,
  and the head with a body facing away from its in port, the type has no
  forbidden combinations: 9,073 states, 155 s. The head becomes lone at
  the event that would set its in port to null.
- **A tail does not contract into a moving head.** Head and tail keep the
  same beat. A tail just behind a moving head would race its step, and if
  it won, the head would be lone in mid-stride and wait for an arrow. A
  tail contracts into the head only once the head is stalled; behind a
  moving head it waits, and contracts into the segment the head's step
  lays.
- **Wetness.** The head has no wet flag. The step into a puddle lays a wet
  segment in the cell the head steps from, so the firebreak lies one cell
  behind the puddle. A rider leaving a pipe into a puddle is not wetted.
- **Fire and clocks.** The flammable cell starts the ignition, so a
  clocked cell (a tail, or a head) catches only once armed. A head stalled
  in the doubling range, or a lone head waiting for an arrow, is armed most
  of the time and catches; a head that is stepping every beat rarely does.
  A head that lights a wall with its match then stands next to the fire,
  and catches it.
- **A blocked lone head turns to face the obstacle**, as before, rather
  than turning about, so that it can use a pick-axe or a match on it.
- **Burning is no longer a fuse.** The step 4 fuse (a beat a segment
  toward the head, a wet head surviving as a lone head) is gone: fire
  spreads at the generic rate in every direction, and a wet segment simply
  does not burn.

## Burning segments and death throes (built)

Decided with the user after the polymer was built; in
`models/games/pipeline.pl`, checked by (u) and (v) in
`tests/test_pipeline.mjs`.

**Burning.** A segment's W is dry, wet or burning. A burning segment is
still a live bonded segment, with its ports and its unit. A flame, a fire
or a burning segment next to a dry segment sets it burning at
`ignite_rate/1` (6 a second per neighbor), so burning runs along the body,
across coils and to flammable fixtures. A burning segment next to a wet
one goes dry at `quench_rate/1` (6 a second per wet neighbor); the wet one
stays wet and never catches. A burning segment goes out by itself
(`burn_out/1`, 0.5 a second) and flares into real fire,
`fixed(fire(snake))`, releasing its bonds (`flare/1`, 0.3 a second), which
splits the snake as before. A head next to a fire or a burning segment
dies.

**Death throes**, modeled on the nematode game (on death every cell
flickers red and black for half a second, then bursts into fragments that
fly outward and slow). A head that dies leaves a skull, `fixed(dead)`, and
keeps its bonds. A segment whose out port points at the skull or at a
doomed cell becomes doomed, `fixed(doom(0))`, at `doom_rate/1` (60 a
second); body segments have no clock, so the doom runs down the neck
quickly (a twelve-cell snake in about 0.2 s). A segment whose out port is
null (the front of a headless piece, behind a fire) is doomed the same way,
and so is one with both ports null, so a tail with no head also does the
throes. A doomed cell steps through `doom(0)` to `doom(5)` on a clock of
0.04 s a phase, drawn bright red and near black in turn (`color/2`), then
becomes a burst, which throws fragments onto its floor neighbors (30 a
second per bond) and becomes a fragment itself (40 a second), so a burst
throws two or three. Fragments walk at random (12 a second in the open) and
fade to floor at 2.5 a second. The rules that turned a stranded tail into
floor are gone: the doom replaces them.

| | states | cases | table bytes | compile |
|---|---|---|---|---|
| before | 9,073 | 1,557 | 604,380 | 154 s |
| after | 9,131 | 1,496 | 637,208 | 130 s |

Where the build differs from the design, and why:

- **The flare and going out are site reactions.** A release from a pair
  reaction cannot reach the pair's other cell, and a single-cell change
  written as a pair reaction (`dir(0)`) has a segment's east neighbor as
  its other cell, which is often a partner: the flare left that partner
  bonded to a fire. As site reactions (`sn(_, _, _, burning) =>
  fixed(fire(snake)) @ R :- release(home)`) the release reaches every
  partner. The other one-cell changes (the doom's phases, a burst ending,
  a fragment fading) stay pair reactions with `dir(0)`: a site reaction
  adds the largest site rate to every cell's attempts on the clocked
  kernel, and the doom's phases run at 2,500 a second, which made the
  whole game several times slower.
- **A burning segment also kills the head from its side.** A head keeps
  its clock busy (a stalled head counts every beat), and a clocked cell
  acts only once armed, so a head beside a burning segment seldom took the
  initiative to die. The burning segment, which has no clock, removes the
  head next to it (`remove(target)`) at the ignition rate. A head beside a
  plain fire still catches it only when armed, as before.
- **A bug in releases.** A head's in port holds only directions, so it
  cannot be released to null, and the release was meant to leave it alone.
  The compiler encoded the missing null as the field's value in the first
  legal state (direction 0), so a flare next to a head turned the head
  around. Such a null is now encoded as invalid and the head keeps its
  port (`lib/rd_bond.pl`).
- **Fragments are fixtures**, `fixed(frag)`, as are doomed cells and
  bursts: the top-level kinds stay at 15, leaving one for the projectiles.
  A fragment blocks the runner and the snake like a wall while it lasts.

## The Moore world (built)

Pipeline moves to `world(moore)` so that projectiles (the next section)
can fly along all 8 directions. Everything else behaves as before, along
the four orthogonal directions: the runner, pipes, flames, the snake,
impulses, traps, fire and water. Headings and ports hold only orthogonal
directions (`orth/1`, from the world's `is_orthogonal/1`), now numbered 0
east, 2 south, 4 west and 6 north; a quarter turn is two steps of the
8-direction circle; and every rule that named no direction (an `r/5`
clause, which would act on all 8 bonds) says `dir(D), orth(D)`.

Two changes to the compiler keep the cost down:

- **Cases for a set of directions** (`merge_direction_irs`,
  `lib/rd_analyze.pl`). A case that comes out the same in every direction
  was kept once; any other was copied into each direction's list with a
  test on the three direction bits. Now a case that comes out the same in
  a set of directions that some of those bits pick out is kept once,
  testing just those bits: `dir(D), orth(D)` is one case testing d's
  lowest bit. Cases are matched by their source clause, since unfolding
  `orth(D)` takes a different fact, and so a different branch number, in
  each direction.
- **Pruning a direction's clauses** (`prune_direction`,
  `lib/rd_unfold.pl`). Before a direction's clauses are unfolded and
  analyzed, a clause is left out when one of its four states, with the
  direction bound, matches no legal state (`me(I, P, 1)`), or when its body
  calls a helper that fails whatever the inputs (`orth(1)`, or
  `arrow(1, R)`). Each test is a bounded search that keeps the clause if it
  runs out. The output is the same; each diagonal direction takes about
  2 s instead of 11.

| | states | cases | table bytes | compile |
|---|---|---|---|---|
| von Neumann (step 1) | 9,131 | 1,496 | 637,208 | 130 s |
| Moore, rules unchanged but restricted | 9,131 | 1,580 | 635,552 | 203 s |
| with both compiler changes | 9,131 | 1,496 | 633,560 | 164 s |

The in-browser compiler builds the same bytes (about 170 s under Node).
The machine was shared with another compile during these measurements, so
the times are a little high.

Deviations: the tests now name directions as 0, 2, 4 and 6, and two of
their bounds were loosened by a unit (a snake of ten stores 7 to 10 units,
of six 3 to 6), since the beat on which a head stalls is not counted and
the new random streams showed the low end.

## Projectiles (built)

A class of flying projectiles, `pj(Kind, Mode, A, T)`, the 16th top-level
kind, and the only states that use all 8 directions. Kind is `ray` or
`bres`, Mode `go`, `stall`, `open` or `seen`, A the step taken next and T
the turn to the step after (0 for a ray; 0, 1 or 7 eighths for a line
follower): 128 legal states.

- **Rays** are 1-step Moore walkers, as `models/test/photons.pl`: a ray
  steps along A; blocked, it stalls and looks at the two cells beside the
  blocked direction (A -/+ 1 for a diagonal heading, A -/+ 2 for an
  orthogonal one), anticlockwise first. An obstacle on one side only turns
  it two directions away from that side; on both sides or neither it
  reverses.
- **Line followers** are the 2-step Bresenham walkers of
  `models/test/bresenham.pl`, all 24 programs: a move takes step A and
  becomes (A + T, -T). Blocked on an orthogonal step, the whole program is
  reflected at once in the surface square to that step; blocked on a
  diagonal step, it stalls and looks at the step's two components, and a
  surface along one negates the component across it, a corner or a tip
  reverses both. A staircase is treated as a flat wall or a corner, as the
  user allowed.
- **Speed and life.** Both fly at `pj_speed/1` (12 steps a second; a look
  takes 1/60 s) and fall to the floor at `pj_decay/1` (0.5 a second), a
  site reaction from any of their states, so a flight lasts 2 s and about
  24 cells on average.
- **What they hit.** A projectile that flies into a flame puts it out, and
  both are gone (the arrows of the next section use this). Fixtures,
  puddles, pipes, snake segments and other projectiles are obstacles to
  bounce off.

Checked by (w): a ray and line followers on slopes 1:2 and 2:1 fly as
their programs say, cell by cell; six bounces off the arena's rock (a ray
off a ceiling, head on into a side wall, into a corner; a line follower
off a side wall on its orthogonal step, off a ceiling on its diagonal step,
into a corner); 81 projectiles live 1.82 s on average against 2 s.

| | states | cases | table bytes | compile |
|---|---|---|---|---|
| before | 9,131 | 1,496 | 633,560 | 164 s |
| after | 9,259 | 1,804 | 759,208 | 234 s |

Deviations:

- **Players and flames are not obstacles.** Listing every kind of
  neighbor as an obstacle cost 2,188 cases and 291 s, since each rule
  that looks at an obstacle is tabulated for each of the 8 directions. With
  five kinds (fixtures, puddles, pipes, snake segments, projectiles) it
  costs 1,804 and 234 s. Next to anything else, a player or a snake head
  say, a projectile simply waits until the cell clears or it falls.
- **The test cannot see a stall.** A stall and its two looks often pass
  within one 1/60 s tick, so (w) checks the heading a projectile leaves
  with, not that it stalled.

## The bow and the quiver (built)

`bow` and `quiver` are objects. A runner holding both, in any slots, fires
an arrow with f: a ray, `pj(ray, go, F, 0)`, put on the floor cell in
front and flying straight the way the runner faces (the runner faces only
orthogonal directions, so arrows fly straight; a line follower would fly
the same way). Each arrow uses up the quiver with chance 0.1
(`quiver_wear/1`): the shot is two reactions, at the key's rate times 0.9
(the quiver kept) and 0.1 (taken out of the inventory). The key latches on
the press and does not repeat, so a press is one arrow.

**What an arrow does.** Pipeline has no wolf or monster; its creatures are
flames. An arrow that flies into a flame puts it out, and the arrow is
gone too. Against walls and other obstacles it bounces as any projectile
does, next to a player or a head it waits, and it falls to the floor
within a couple of seconds. It does not hurt the runner or the snake.

**The snake's mouth.** A snake has no use for a bow or a quiver, and
letting it carry them would add a fifth to its head and pipe-rider states.
`mouth/1` lists what it can hold (anything but those two); a head with an
empty mouth that meets a bow or a quiver stalls, as at any obstacle.

Checked by (x): no arrow without both objects (four inventories), an arrow
in front flying straight up the column, the quiver used up by 0.1 of 400
shots within four standard deviations, a flame put out.

| | states | cases | table bytes | compile |
|---|---|---|---|---|
| before | 9,259 | 1,804 | 759,208 | 234 s |
| after | 11,157 | 1,820 | 803,176 | 255 s |

## Directed castle walls (built)

A wall segment that carries its outward normal, `fixed(dw(Kind, N))`, N
any of the 8 directions, Kind `outer` or `inner`: 16 fixtures. The old
undirected wall tiles stay. Everything treats a directed wall as a wall
(the runner turns to face it, riders bounce, impulses stop, flames turn
left), except projectiles and moving snake heads, which reflect off it.

**One read.** A mover heading X that meets a directed wall reflects in that
single pair reaction, from the wall's normal alone, with no stall and no
looks. If X meets the wall against its normal (more than a quarter turn
from N, so the dot product is negative) the reflection is specular, in the
mirror at right angles to N: X goes to 2N + 4 - X (mod 8). Head on (X = N
+ 4) that reverses it, and off a diagonal face an orthogonal heading turns
a quarter. A heading along or away from N (a mover meeting the wall from
behind, or grazing it) reverses. A line follower reflects its whole program
in the same mirror, which reverses its turn, so a 1:2 line comes off as a
1:2 line; along the normal it reverses both steps.

**The snake.** A head with a body cannot turn in place: it faces away from
its in port. Meeting a directed wall ahead, it takes the reflected heading
as a mode, `veer(left)` or `veer(right)`, and on its next beat steps that
way (laying a segment as any step does); a reflection straight back stalls
it, as an ordinary wall does. A veer into something that stalls the snake
stalls it, into something that kills it kills it. A lone head treats a
directed wall as a wall: it turns to face it.

**Look.** Stone, with a small arrowhead at the edge its normal points
through. Orthogonal pieces are brick walls; an outer wall's diagonal piece
is a round stone (a circle, the convex buttress) and an inner wall's a
square turned to stand on a corner (pointed, the concave corner), simple
shapes rather than game-icons, which have no quarter-round tiles.

Checked by (y): rays and line followers (straight and on a slope) off all
8 normals, three headings against each and one grazing (96 reflections),
none stalling; a snake heading east veers south off a wall facing
south-west and north off one facing north-west, and stalls head on.

| | states | cases | table bytes | compile |
|---|---|---|---|---|
| before | 11,157 | 1,820 | 803,176 | 255 s |
| after | 12,389 | 1,952 | 993,456 | 332 s |

Deviations:

- **Two head modes for the snake.** The bounce had to be one reaction
  between the head and the wall, which cannot move the head sideways (the
  cell it would step into is a third cell). The head records the side and
  steps on its next beat; the modes and the 16 walls add 1,232 states.
- **Cost.** The head's modes double the states of a head with a body, and
  the head's rules are among the most expensive to merge against the
  fixtures: compile time rose from 255 s to 332 s, and the worst case per
  attempt from 8,927 to 10,974 instructions.

## Lights, gases, hit points and snake senses (built)

Five steps, each checked in `tests/test_pipeline.mjs` ((z) to (dd)). The
compile times were measured with two or three compiles at once on a
shared machine, so they run high.

| step | states | cases | table bytes | compile |
|---|---|---|---|---|
| before | 12,389 | 1,952 | 993,456 | 332 s |
| 0. lights | 12,390 | 1,952 | 993,456 | 331 s |
| 1. the new objects in the level | 12,390 | 1,952 | 993,456 | 329 s |
| 2. gases | 12,798 | 2,095 | 1,055,088 | 363 s |
| 3. hit points, buffs and debuffs | 272,174 | 2,199 | 3,015,320 | 578 s |
| fewer runner states (below) | 249,070 | 2,138 | 2,330,992 | 562 s |
| 4. snakes and objects | 251,199 | 2,176 | 2,720,144 | 688 s |
| 5. snake senses | 251,797 | 2,245 | 2,866,720 | 754 s |
| fewer objects, objects gulped (below) | 181,198 | 2,157 | 2,111,720 | 774 s |
| projectiles' looks on any fixture, drinks leave the slot | 181,198 | 2,157 | 2,068,168 | 802 s |

**Lights.** `ambient_light(0.25)`; a lamp fixture, `fixed(lamp)`, gives a
steady warm light of radius 3 with a 6% flicker; fire, flames and burning
segments a red light that flickers by 45% on a time scale of 0.15 s
(plasma brighter and faster); snake segments pale blue, radius 1; a
snake's head bluish white, radius 2 (1 when the snake is short); walls and
rock a very faint green, radius 1. There is no torch object yet, so no
torch light.

**The level** gains, off the scripted route: three lamps, a drain beside
the vault's pipe, a puddle in the hall, a wooden wall over the gem pocket
(a match opens it as the pick-axe does), a barrel, a stone block, a bow, a
quiver, a match, an empty bucket, west-facing castle walls along the hall
with an inner corner, a vent of fumes in the hall's south wall and a
health potion in the vault. The scripted run still takes every gem.

**Gases.** `gas(K)`, the 16th top-level kind. To make room, the runner's
waiting and fumbling states first shared one kind, `busy(Mode, ...)`
(written as two clauses with constant first arguments they were two
alternatives, 17 kinds in all, and the compile time doubled;
spec/pipeline-next.md, "Compiler notes"); after step 3 the waiting state
went altogether (below). `gaseous(K, Birth, Death, Diffuse, Mass)` gives each
kind's rates: a walk onto floor neighbors at Diffuse per bond, a copy onto
a floor neighbor at Birth per bond, death at Death, with Death > 4 Birth,
so a puff is a subcritical birth-death process that billows and dies
away. A kind in `passes_gas/1` swaps with another kind at Diffuse
min(1, M1 / M2). The kinds: steam (3, 13, 8, 0.02; from a flame going out
in a puddle and a fire boiling a puddle), dense poison (1.1, 5, 1.5, 0.2),
light poison (3, 13.5, 8, 0.05), flammable fumes (2, 9, 4, 0.08; puffed
by vents), venom (3.5, 12, 6, 0.06; a snake's breath, poisonous and
flammable) and plasma (3, 20, 10, 0.01). Flammable gas next to anything
burning catches at 40 a second per bond; plasma lights wooden fixtures at
the same rate, so a cloud goes up at once. Everything passes through a gas
or scatters it: the runner swaps places with it, and a sliding crate, a
thrown object, a projectile, a snake's head and a flame scatter it.
Walking into plasma kills.

**Hit points, buffs and debuffs.** `me(Inv, HP, Buff, Face)`,
`busy(Mode, Inv, HP, Buff, Face)`, `pp(S, T, Inv, HP, D)`: 8 hit points and
one of none, strength, fire resistance, berserker, invisibility, poisoned,
sedated or burning. The objects are 15 in 4-bit slots (the potions of
strength, health, antidote, fire resistance, berserker and an unknown
potion; apples; and the old ones; see "Fewer objects" below).
The runner acts on its clock, so time passes for it in beats: a step
carries the beat's chances, `fate/5` (burning: a hit point one beat in six,
worn off one in twenty; poison: one in twelve and one in forty; buffs wear
off about one beat in a hundred), and a runner standing still takes the
same chances through tick reactions at its pace. Damage: spikes and walking
into a fire kill outright (with fire resistance a fire costs a hit point);
a flame costs 3 and sets the runner burning (fire resistance: 1, no
burning; a berserker takes one less); plasma next to the runner costs 2 at
6 a second per bond and kills outright at 1 a second (fire resistance
halves the damage and prevents the kill); poison gas and venom poison; a
snake's bite costs 2. A puddle puts out burning, an antidote cures poison,
entering a pipe ends any buff or debuff. Strength wears off at a push with
chance 0.1, 0.2 or 0.4 for a barrel, a crate or a stone block. A
berserker's pick-axe never fails; eyes do not see an invisible runner,
which is drawn faint; a sedated runner's clock runs at half pace (taps
stay latched 0.4 s so that its beat takes them). An unknown potion is one
of seven effects with chance 1/7; health restores every hit point and an
apple one. Drinking or eating leaves the slot empty (a used-up tool still
moves the next object up; for the drink that kept its table keyed on the
second slot, and it was cut for the browser's compiler, below).

**Fewer runner states.** With hit points and buffs the runner had 272,174
states in 23-bit codes, and the snake's wetness on top of them ran the
compiler out of stack writing the module (3.7 MB of tables, 804 s with a
larger stack). Two changes take the runner back to 22-bit codes, which
halves the legality bitmap of the bond checks (one bit per code): the
runner no longer waits for a pushed crate to move and follows it (it
stays put, and its next step takes it into the gap), so the waiting state
is gone and the fumbling one is `fumble(Inv, HP, Buff, Face)` again; and a
runner in a pipe is `pp(S, Inv, HP, D)`, the segment and the junction's
traversal state one field (h, v, j, and jl, jb for a junction tried to the
left and both ways).

**Fewer objects.** With all five steps the browser's compiler
(`tests/test_web_compiler.mjs`) ran out of memory writing the module,
which the native compiler still wrote; it wrote the model with 2.3 MB of
tables and failed at 2.6 MB. Three objects went: meat, the potion of
invisibility and the secret poison (crafting is still to come, and the
unknown potion can still be poison or invisibility). With 15 objects a
slot takes 4 bits and the runner's codes 20, which quarters the legality
bitmap again and cuts the runner's states to about 65,000 on foot. Their
effects stay defined (`drink/6`, `swallowed/3`) for when they come back.
That still did not fit when the browser's compiler had compiled other
models first, as the test does in its batches; the last cut was in the
projectiles: a stalled projectile's looks now take every fixture for an
obstacle (a directed wall too, which they used to wait beside), so their
tables, six cases keyed on the whole fixture field and half of all the
table entries, no longer key on it. Those tables were sparse, so that
took off only 43 KB, and the browser's compiler still runs out of memory
on Pipeline in its batch (spec/pipeline-next.md, "Compiler notes"), though
it compiles the model on its own in a fresh instance.

Measured: burning from 8 hit points costs 2.84 on average and kills one
time in nine; the unknown potion's seven effects come up 40 to 55 times
each in 350; pushes wear strength off 0.09, 0.19, 0.41 of the time.

Deviations:

- **No hit-point meter.** `gain/2` credits only the terminal at the source
  cell, and most damage comes from the other cell. Hit points are pips over
  the runner and the buff tints it.
- **Held objects are not drawn on the runner.** The keys of a character
  are worked out from one state per combination of the fields its icons
  read; with the objects drawn that was 92,416 states and the compiler ran
  out of stack.
- **Apples are objects**, `fixed(obj(apple))`; the snake still eats them
  for 4 units.

**Snakes and objects.** A snake carries what it did (keys and tools,
`mouth/1`). A head with a body deals with an object ahead in place, on a
beat (`gulp/5`), and steps into its cell on the next: it swallows potions
and food and destroys any other object it cannot carry (the bow, the
quiver, a tool when its mouth is full). The beat costs the snake a cell,
which a unit more to store pays back. (Done within the step, as at
first, the object cases made the step's tables several times as large and
the browser's compiler ran out of memory; a turn onto an object waits, and
a veer off a castle wall goes onto bare floor only, for the same reason.)
A lone head still swallows or picks up as it steps. Every potion wets the head, `hd(In, Mode, S, O, Wet)`,
Wet dry or wet. Food, health and the protections (fire resistance,
berserker, invisibility, an antidote) add stored units (apple 4, meat 8,
health 4, protections 2). A wet head lays wet segments and dries with
chance 0.2 a step; fire next to a wet head dries it instead of killing it.
Holding b breathes puffs of venom onto the floor in front; a moving head's
step waits while b is held (spec/pipeline-next.md, "Compiler notes", on
why).

Deviations:

- **Two levels of wetness.** The request had the protections make the
  head wetter than other potions. With three levels (dry, wet, soaked) on
  the head, the lone head and the pipe rider, and then on the head alone,
  the compile of step 5 ran out of stack in the code emitter (3.7 MB of
  tables at step 4); with two the protections wet the head as any potion
  does and add units instead.
- **A lone head is always dry.** Going lone, riding a pipe or regrowing
  from a lone head dries the head, which keeps the lone head's states as
  they were.
- **The step into a puddle** still lays a wet segment in the cell it
  steps from, and does not wet the head.

**Snake senses.** Now and then (once a second) the segment just ahead of
the tail takes up a pulse (the fifth field of `sn/5`; the tail
itself is clocked, and a pulse held there took its beats, so the snake
grew). A
segment passes it on to the one its out port points at with chance
q = 0.5 and drops it otherwise, at 60 a second. A
head with nothing stored that receives one gains a tail-proximity point,
S = -1 and then -2 in the stored-length field, and each step fades a point
with chance 0.01; a stalled head spends pulses. A point gained changes
the head's state, which starts its clock's delay again and costs it a
step (the part of a beat it had waited, half a beat on average), while
the tail keeps contracting, so at first a snake of 4 shrank a cell at
every point; now the segment that passes the pulse takes a unit (L = 1)
in return half the time, and the tail pauses a beat for it when it gets
there, as for any unit, so the length holds on average and wanders by a
few cells. The snake is short while it holds a point; a stalled head
counts its beats up from its points, and a head going lone forgets them.
Measured on snakes running round an open row (from 4, 5, 8 and 9 cells,
90 s each): short 0.98 of the beats at 4 or 5 cells and 0.00 at 8 or
more. A short snake
cannot breathe venom, its head lights one cell, and it pushes (0.3 a beat,
against 0.8) and bites (0.15, against 0.5) less. A snake that is not short
pushes any pushable object in front of it; a failed push stalls it, so a
blocked object does not hold it forever. A pick-axe in the runner's first
slot, or a lone head's mouth, cuts the segment in front: the segment is
gone, the partner behind (its out port pointing at floor) does the death
throes and so does the rest of that part, and the partner ahead has its
in port nulled (a new rule for an in port pointing at floor, at the doom
rate), so the part with the head gains a tail.

Deviations:

- **The cut releases no bonds itself.** Written with `release(neighbor)`
  it lengthened the compiled attempt by half and the compiler ran out of
  stack writing the module; the partners let go by the rules above,
  within a tick.
- **Bites.** Pipeline's snakes had no attack; "attack rate" is read as a
  bite at a runner in front (2 hit points).
- **The snake's length wanders.** A point restarts the head's clock (the
  compiler restarts a clocked cell's delay at any change of its state), and
  the repayment is right only on average, so a snake's length drifts by a
  cell at a point; with a pulse a second and points lasting about a
  hundred steps, snakes starting at 4 and 5 cells were seen between 2 and
  7 over 90 s.
- **A push, a bite, a breath and a shot take the beat** with
  `reset_clock(home)`: they leave the actor's own state as it was, and a
  clocked cell whose state does not change stays armed and acts again at
  once (without it a snake bit a third of its beats instead of half, and a
  held arrow pushed a crate on and on).
- **Points and stalls.** A stalled head keeps its points in the field and
  counts its beats up from them; clearing them in the stall rules made the
  tables explode (spec/pipeline-next.md, "Compiler notes").

## Fire

- **Snakes burn.** First designed as a slow fuse (a flame that meets the
  tail sets it burning, and the fire runs along the body toward the head a
  segment a beat), and built that way in step 4. The polymer replaces it:
  segments burn like any flammable cell, and the chain splits where one
  burns (see "The snake as a polymer (built)").
- **Water puts it out.** A snake that passes through water lays wet
  segments, which do not burn, so going through water makes a firebreak.
- **Flammable fixtures.** Some walls (wooden walls) and some impassable
  objects (crates) are flammable. A flame next to one sets it burning; it
  burns for a while, sets its flammable neighbors alight, and burns out to
  floor, opening a way through.
- **Matches** are an object. Used, they set fire to the flammable cell in
  front (or start a flame on floor). Each use consumes one match.

## Water

- **Drains** are special wall cells. A drain absorbs water from the floor
  next to it, and replenishes it, putting a puddle on an empty neighbor
  now and then, so water comes and goes near drains.
- **Puddles** are water on floor. A snake stepping into one lays a wet
  segment (see above); a puddle would put out a burning runner (if runners
  could burn).
- **Buckets** are full or empty. A full bucket used on a flame (or a burning
  cell) puts it out and becomes empty, no longer consumed. An empty bucket
  used on a puddle or a drain fills.

## Impulses through pushable objects

A pushed crate carries an impulse, `imp(D)`, and moves if the cell ahead is
floor. Today an impulse that is blocked fizzles. When the blocker is
another pushable object, the impulse passes on instead, with probability

    p = min(1, 2 m1 / (m1 + m2)) (1 - mu)

where m1 is the mass of the object carrying the impulse, m2 the mass of the
one blocking it, and mu the friction (of the floor, or a constant). The
first factor is the fraction of velocity an elastic collision passes from
m1 to m2 (2 m1/(m1 + m2)), capped at 1. With probability 1 - p the impulse
fizzles and both stay put. So a light crate barely moves a heavy one, a
heavy one passes its impulse to a light one almost surely, and a row of
equal crates passes it along with probability (1 - mu) per contact, as in a
row of balls hit end on.

The two outcomes are two reactions of the blocked object with the one
ahead, at rates r p and r (1 - p), so the probabilities come out of the
rates. Masses need pushable objects of different kinds: proposed a light
crate (barrel), a crate and a heavy crate (stone block), masses 1, 2 and 4.
An elastic collision with m1 > m2 would also leave m1 some velocity,
(m1 - m2)/(m1 + m2) of it; that could keep a residual impulse on the first
object with that probability, at the cost of one more outcome.

## Unreliable objects

Some objects fail stochastically for some uses: the use's outcome splits
into success and failure by rate. Proposed: a match fails to light with
probability 0.3 (and is still used up); a pick-axe fails to break the wall
with probability 0.2 (and is kept); a wrench slips with probability 0.1 (and
is kept). Failures cost the beat.

## Cost

Every flag multiplies states, and the compile time grows with them (1,569
states compile in about 20 s; 29,331 in 143 s). The largest new sets are
the snake's head on foot (direction, S, object, wet: about 2,400) and the
lone head in a pipe (segment, traversal, S, object, heading: about 11,000).
The keyed site and game tables (states up to 32 bits) keep the tables
proportional to the fields rules read, so the risk is compile time, not
table size.

## Order of work

1. Objects and fire without snakes: matches, flammable walls and crates,
   full and empty buckets, drains and puddles, stochastic failures. Built.
2. The snake on foot: steering, stalling, bunching, the object, death. Built.
3. The lone head in pipes and the release. Built.
4. Burning snakes and wet firebreaks. Built.
   Steps 2 to 4 were later rebuilt with the snake as a bonded polymer.
5. The procedural level generator (stopped earlier; it edits `pipeline.pl`
   too, so it builds on the above).
