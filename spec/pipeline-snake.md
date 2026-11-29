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
