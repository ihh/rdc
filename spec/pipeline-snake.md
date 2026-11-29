# Pipeline: snakes, fire and water (design)

Additions to `models/games/pipeline.pl`, collected from the design
conversation. Everything stays a reaction between a cell and one neighbor:
the snake is a chain of cells each pointing to the next segment toward the
head (as in `models/games/snake.pl`), one-way, with no consistency check
between neighbors. Parameters: N = 4, K = 2.

## What was built

Steps 1 to 4 of the order of work are in `models/games/pipeline.pl`, with
a scene for each mechanism in `tests/test_pipeline.mjs` ((m) to (u)). The
values proposed here are the ones used. Step 5, the level generator, is
not done, so the hand-made level has none of the new objects or fixtures
yet; it gained a spawn cell for the snake (`&`).

| step | states | compile |
|---|---|---|
| before | 1,569 | 18 s |
| 1. objects, fire, water, masses, failures | 3,499 | 68 s |
| 2. the snake on foot | 8,395 | 128 s |
| 3. the lone head in pipes | 11,435 | 171 s |
| 4. burning snakes | 11,440 | 175 s |

Most of the compile time goes to merging the tables of the runner's and
the head's rules against the fixtures (`merge_group` in `lib/rd_units.pl`),
not to the number of states.

Where the build differs from the design, and why:

- **Payout.** The tail does not wait until S reaches 0: it would need a
  signal from the head. Each step of a paying-out head lays a fed body
  cell instead (snake.pl's bolus), and the tail digests it by skipping a
  beat. The snake still grows to S + 1 cells, over the next 2S beats or
  so, with no signal from head to tail. A lone head's first step lays the
  tail and counts as one unit.
- **Doubling.** An outcome that leaves a cell unchanged is not an event,
  so "doubles with probability 1/S at each beat" cannot be a choice made
  at each beat. The bunched head doubles at a rate of 1/(S - 1) beats
  instead, which with the clock's one-beat delay waits S beats on average,
  the same mean.
- **Failures cost the beat** by a change of state: a kept object that fails
  leaves the runner in `fumble(Inv, Pushes, Face)` and the snake's head in
  the `fumbled` gait, for an instant, before the clock's delay runs again.
  An unchanged outcome would not count, and the key would simply be tried
  again. A thrown object that fails lands unused (or is gone, for a match).
- **Impulses** were built in step 1. A push that passes its impulse on to
  the next object leaves the runner where it was, its push not spent.
- **The snake's head.** A lone head moves only on an arrow (any of the
  four), so a new snake and one just out of a pipe wait for the player; a
  moving head steps forward on its own as in snake.pl. Only a lone head
  throws and uses its object: a moving head is always stepping and a
  bunched head is counting. A head holding an object treats another object
  as an obstacle. The snake starts as a lone head holding 3 units.
- **Wetness.** A head is wet while it stands in a puddle, so a puddle makes
  one wet segment (the puddle's cell). A head in a pipe has no wet flag; it
  comes out wet only into a puddle. Fire that reaches a wet head goes out
  and leaves a lone head.
- **Fire.** A burning fixture is `fire(K)`, remembering K, so a full bucket
  leaves the wall or crate as it was. Fixtures light at 6 a second per
  bond and burn for about 2 seconds (gamma shape 10), so fire spreads along
  a wooden wall almost surely. Only a flame walking into a snake's dry tail
  lights it (a burning fixture does not); a flame meeting a wet tail dries
  it and turns away. A burning snake segment lights flammable fixtures
  beside it, and a full bucket puts it out, leaving it the tail. A
  pick-axe also breaks wooden walls.
- **Water.** A flame goes out in a puddle, taking it. Walking into a puddle,
  or a crate sliding into one, splashes it away. Drains fill and soak at
  0.1 a second per bond each, so a drain's floor neighbor holds a puddle
  about half the time.

## The snake

A second character beside the runner, with its own spawn, chosen when a
terminal joins. Its head carries one object (4 bits: up to 16 kinds), picked
up by stepping onto it, thrown with t and used with u, as the runner's.
The head steps one cell a beat; the tail contracts one cell a beat.

Its own body, a monster or a flame meeting the head kills it. Walls, rock,
closed doors, bars, crates and other obstacles stall it.

### Bunching

A stalled snake's tail keeps contracting, one cell a beat, and the head
counts the beats into its stored length S, which starts at 0:

- for the first 2^N = 16 beats, S increases by 1 each beat;
- after that, S doubles with probability 1/S at each beat (an approximate
  counter), up to 2^(N+K) = 64;
- S then stays at 64.

The tail removes one cell a beat while the head counts one a beat, so S
tracks the length absorbed without any signal from tail to head. A snake
longer than 64 loses the excess. S takes 19 values (0..16, 32, 64): N bits
for the linear part plus the doubling steps, 5 bits in all.

The head cannot move again until the tail has contracted into it. It is then
a single particle, a lone head holding S and its object.

### Pipes and release

Only a lone head enters a pipe, and it rides as one particle under the
pipes' junction rules. Where it leaves the pipe (or moves off on open floor)
it emerges one unit at a time: each step lays down a body cell and
decrements S (in the doubling range, S halves with probability 2/S per
unit, so the expected payout equals what was stored). The tail stays put
until S reaches 0; then the snake moves normally.

## Fire

- **Snakes burn like a slow fuse.** A flame that meets a snake's tail sets it
  burning. A burning segment burns out after a beat (it becomes ash, then
  floor) and sets the segment it points to burning, so the fire runs along
  the body toward the head, one segment a beat. When it reaches the head the
  snake dies.
- **Water puts it out.** A head that passes through water lays wet segments
  (the cell it leaves while wet). Fire that reaches a wet segment goes out
  there, and that segment dries. So going through water makes a firebreak,
  and the part of the body behind it survives.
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
- **Puddles** are water on floor. Walking through one wets a snake's head (see
  above) and puts out a burning runner (if runners can burn).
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
5. The procedural level generator (stopped earlier; it edits `pipeline.pl`
   too, so it builds on the above).
