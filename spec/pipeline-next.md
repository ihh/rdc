# Pipeline: the next batch (design)

Requested after the five steps of the current batch (death throes and
burning segments, the Moore world, projectiles, arrows, directed castle
walls; spec/pipeline-snake.md). Everything stays a reaction between a cell
and one neighbor, or a site reaction. Hit points, buffs and debuffs are
now built, with 4-bit slots for the time being (spec/pipeline-snake.md,
"Lights, gases, hit points and snake senses (built)"); class and level,
and the rest of this page, are still to come.

## Prerequisite: the bond legality bitmap (done)

The compiler no longer enumerates every legal state for the bond checks:
a structural legality test reads the cell type instead (lib/rd_bond.pl,
rdc-compiler-perf branch).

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
4-bit slots for now (a red key; potions of strength, health, fire
resistance, berserker and an unknown potion; apple; wrench, pick-axe,
full and empty bucket, match, bow, quiver; a coil of rope, which took the
antidote's place, see "Rope (built)"). Meat, a potion of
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

## Rope (built)

Requested: the runner gets incoming and outgoing rope-tying ports; a coil
of rope is an object; rope is a Moore polymer with taut and loose units
that wriggles, taut rope preferring to be straight; moving away from a
loose rope makes taut rope, taut rope pulls the character back, and a
character cannot make taut rope while tied to taut rope; tension commutes
rapidly; crates and stone blocks are tieable and are pulled onto taut rope
(conserving length); a bend at a corner snaps unless threaded through a
pulley (a heavy pushable, not pullable object, which becomes a rope
monomer); tying uses a coil and each further coil adds a loose monomer
when moving; rope burns and breaks at once; taut free ends decay like
snake tails; snakes break loose rope and bunch at taut rope; blades and
arrows break rope.

Built as asked, with these changes, each to keep the states and cases
affordable (with fumble tied as well, about 500,000 states, the native
compiler ran out of its 1 GB stack listing the legal states):

- **The antidote made way for the coil.** With the coil as a 16th object
  the slots took 5 bits and Pipeline had 351,847 states; the native
  compiler and a fresh browser instance both built it, but in
  `tests/test_web_compiler.mjs --all` the batch's instance then ran out of
  memory on `models/test/replicate.pl`, a later model in the same
  instance. Without the antidote (its effects stay defined) the slots stay
  at 4 bits, and the batch passes. Poison still wears off by itself.

- **No ports on the runner.** The runner's fifth field is its tie: none,
  loose or taut. Ports on the runner (9 values each, two of them) would
  have multiplied its 65,000 states on foot by 81. The rope's last unit
  points its out port at the runner instead, and a step lays a unit with
  a null in port, which the unit still pointing at the vacated cell links
  to at once (300 a second). The tie's tension is that of one more unit,
  held by the runner: a step lays its loose unit and leaves it taut, so a
  taut runner cannot step, and tension swaps between the runner and its
  last unit as along the rope.
- **Tying needs a free cell behind.** u with a coil steps the runner back
  a cell and leaves the first unit in the cell it left, pointing at what
  it faced; anything that is not a crate or a stone block lets go of it,
  which leaves a rope with a free end. u with an empty first slot unties.
- **Coils pay out when taut.** A coil in the first slot (not any slot)
  is used up when the runner is taut and makes it loose again, one more
  loose unit; checked in the step itself, it keyed the step's tables on
  the first slot beside the hit points and buff (about 1 MB of tables).
- **Threaded pulleys** are the kind sheave of a unit: they swap tension
  but never snap, haul, pull, wriggle or burn; a taut sheave at a free end
  slips off and leaves the pulley. Threading happens when a loose tied
  runner walks into a pulley (they change places). A threaded pulley
  cannot be pushed.
- **Snapping** is a taut unit (not a sheave) whose ports are a right angle
  apart with a wall, rock, castle wall or wooden wall in the cell between
  them, at 3 a second.
- **Fumbling lets go.** The fumble state carries no tie (that would have
  added 220,000 states): a tied runner that fumbles a tool lets go of its
  rope, as does one that enters a pipe or dies. A tied runner opens no
  doors.
- **Ports let go of a short list:** floor, a snake's segment, fixtures,
  untied runners and units that do not point back. Every kind listed made
  some 500 cases; a port left pointing at, say, a gas lets go only when
  that cell becomes floor.
- **A pick-axe cuts rope only in hand** (a thrown one lands beside it),
  keeping the pick-axe; rope burns from fire on any of its 8 sides, at 40
  a second (as fast as flammable gas), so a burning rope burns along.
- **A runner tied to nothing** (its rope cut or burnt at its end) still
  lays a unit as it steps, which frays away: it drags a short stub until
  untied.
- **Rope is a top-level kind, and pushed objects in motion are fixtures.**
  Bond ports must be fields of a top-level alternative (lib/rd_bond.pl
  reads each alternative's ports from one legal state of it), so rope
  could not be a fixture; imp(K, D) became fixed(imp(K, D)) to keep the
  kinds at 16.

States, cases and tables: 181,198 states in 20 bits, 2,157 cases,
1,944,376 table bytes and 156 s before rope; 312,762 states in 22 bits,
2,528 cases, 1,997,136 table bytes and 146 s with it (351,847 states in
24 bits, 2,145,424 table bytes and 162 s with the antidote kept).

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
- **Pipeline in the browser's compiler test (resolved).** Before the
  compiler round merged, Pipeline ran out of memory in its batch of
  `node tests/test_web_compiler.mjs --all`. With it merged the batch
  passes (Pipeline about 155 s in the instance). The instance's memory
  still grows with each model: a Pipeline of 351,847 states passed but left
  too little for `models/test/replicate.pl` after it (see "Rope (built)").
- **Bond ports on top-level alternatives only.** `bond_tables/4` and
  `bond_styles/4` take each alternative's ports from one legal state of
  it, so a port nested in a fixture (`fixed(rope(I, O))`) is not seen
  (`bond_style_unknown_pair`).
- **Legal states and memory.** At about 500,000 legal states (the runner
  and its fumble state each tied) the native compiler ran out of its 1 GB
  stack in a findall before the analysis; at 351,847 it fits (162 s).

Met in the batch of 2026-11-30 (objects, buffs and combat; neck and body;
terrain; day and night; wind), worked around in the model:

- **5-bit slots still do not fit the browser.** With 25 objects in 5-bit
  slots (638,355 states once the fumbling state was dropped) the native
  compiler built Pipeline cold in 199 s (2.1 GB peak resident), and the
  browser's compiler ran out of its 1 GB stack at about 80 s every time.
  Live data after the analysis was 145 MB natively against 62 MB for the
  312,762-state model, and the clock bounds' family tables of the runner
  and the head had 32,768 keys where they had 16,384; the memo of unit
  tables that `family_table/6` keeps across an alternative's families
  grew by about 90 MB a family. The same build with a `garbage_collect`
  before each alternative's refinement fitted in 1 GB natively, so part of
  the overflow is garbage the stack limit counts. Back at 15 objects in
  4-bit slots (247,261 states) the browser compiles Pipeline in 129 s,
  1.37 GB resident.
- **Sparse codes for structured objects.** `key(C)` with four colors made
  a slot a tagged union whose codes ran to 105 for 26 objects, and the g
  rule's table (two slots and an object) went over the case budget; the
  objects are atoms now.
- **The bite read the whole inventory.** A shield counted in any slot made
  the head's blocking rule enumerate every inventory beside the head's
  stored length and object (`compile_budget_exceeded`); the shield counts
  in the last slot, which the pattern names (`me([_, Sh], ...)`).
- **A fourth bit in the head's mouth** doubled the head's clock-bound
  tables (16,384 to 32,768 keys) and helped push the cold compile over the
  stack; the mouth keeps to 8 values.
- **Diagonal bonds in every snake rule.** Letting segments bond in all 8
  directions (for splices) took the browser's compiler to its 2 GB of
  memory (`rd_units:link_offsets`); restricting the pulse and neck rules
  to orthogonal bonds and the relink to diagonal ones brought it back
  (134 s, 1.29 GB resident).
- **A clocked head misses slow reactions.** A head acts only on its beats,
  and its stall counting fires at the beat rate, so a reaction of the head
  at 60 a second (dying when its in port points at a doomed cell) fired
  about one beat in ten; it runs at ten times the beat rate.
- **Terrain on the movers.** Every mover carrying its terrain (runner,
  snake, gases, projectiles, puddles) gave 1,171,172 classes in the game's
  per-state tables, past their budget of 2^20 (`state_table_over_budget`,
  `lib/rd_keyed.pl`); the runner's tie and terrain as two fields, or as one
  field nesting a term (`on(G)`), had sparse codes. With only the runner
  (6 values: four terrains untied, loose, taut) and puddles carrying it,
  445,519 states, the native compiler built Pipeline in 195 s (2.7 GB
  resident; the analysis alone 158 s, live data 321 MB after it), and the
  browser's compiler ran out of its 1 GB stack. A bite whose key held the
  runner's terrain had 98,784 rows, and the uniformization bound
  (`case_top_profile/2`) ran out of the native stack first.
- **A rule body that only calls helpers is not unfolded on the neighbor.**
  `entered(X, G, Y, G2) :- bare(X, G2), under(G, Y)` left the neighbor
  whole in the step's key (`case_table_over_budget`); its clauses name the
  neighbor's pattern.
- **The browser's compiler at its limit.** After step 4 (248,923 states,
  1.44 GB resident in the browser's compiler under Node) every version of
  step 5 ran out of the 1 GB stack: with four wind directions and shoved
  runners, without the strong runner's shove, without wind, and with one
  wind direction and no shoving. Leaving out the fire arrows' projectile
  kind (when fire quivers are not carried) made room for all of it
  (165 s, 1.39 GB). Builds this close to the limit may fail on another
  run; a larger stack in the browser's Prolog, or less garbage held across
  the clock-bound tables, would give the next batch room.
- **Ambient light is a constant.** `ambient_light/1` is one number that
  the viewer applies at all times (`runtime/rd_game.mjs`); a day and night
  cycle wants an ambient level that follows a time function (a
  `time_basis/3` name, say). Pipeline approximates it with sky windows,
  fixtures that turn with the square wave and emit light by day.
  (Resolved 2026-12-03: `light/4` and `ambient_light/1` take a brightness
  that follows the game time, a time basis by name among them, and
  Pipeline's windows and open ground give daylight that way.)
- **Coupled fields and the compile budget.** With the runner's terrain
  field constrained by its tie (`footed/2`: tied runners on earth only),
  the step rules went past the compile budget (`compile_budget_exceeded`);
  with one field holding both they compiled.

Met building hands, classes and pushable crafting (2026-11-30), worked
around in the model:

- **A joint field is keyed when a rule only copies it.** A field whose
  values are one compound term with correlated arguments (`k(C, D, N)`
  from a `kit/1` helper in `cell/1`) is a `joint` field, and
  `classify_recs/6` in `lib/rd_analyze.pl` makes a joint record a key
  whenever one of its holes reaches an output, so a rule that carries the
  kit unchanged is still tabulated over all its values (the runner's
  turn rule keyed on the kit and the whole fixture, 20,958,336 entries,
  `case_table_over_budget`). Reproduction: `cell(w(X)) :- between(1, 40,
  X).`, `cell(me(K, F)) :- kit(K), member(F, [0, 2, 4, 6]).` with
  `kit(k(C, D))` not a product, and `me(K, F) + w(X) => me(K, D) + w(X)
  @ 1.0 :- dir(D), F \== D.`: `--summary` shows `key [a@2(joint),F]`. A
  whole field (a union) is passed through. The model first made the kit a
  union by class, `Class(Dominant, Off)`, then an atom per legal triple;
  both kept every rule that reads the status keyed on the whole kit
  (7.3 MB of tables). The kit is now a product of three fields,
  `k(Class, Dominant, Off)`, and the pickup rules keep class objects to
  their class (3.25 MB). The game-layer merge of 2026-11-30 (copies of a
  joint field passed through) came after this change.
- **Unfolding a helper on the neighbor needs its branches disjoint in the
  states.** When the helper's first argument is not a field but a value
  the body computes from one (the dominant hand, read from the kit with
  `kit/4`), `works(D, F, X, Y, L)`'s clauses overlap on the neighbor
  (`fixed(wall)` for the pick-axe, `fixed(P)` for a blade), the call is
  not unfolded, and the rule keys on the whole neighbor (36,472,044,400
  entries). The model gives each tool its own helper with disjoint
  patterns (`picked/3`, `severs/2`, `kindled/2`, ...). The same held for
  `halts/1` with two clauses on `me/5`, for `mass/2` with a clause
  `mass(K, 1) :- light(K)`, and for `solid/1` at 16 clauses.
- **A helper with a clause per class uses up the unfolding depth.** With
  `kit/4` written as four clauses (one per class) the compiler unfolded it
  first, and its depth of 4 ran out before the neighbor's helper; one
  clause using `=..` kept it a call (the product kit has no `kit/4`).
- **Sparse codes in the kit, the pose and the fixtures.** A union's radix
  is its largest code plus one: the union kit had 708 values and a radix
  of 3,495 (the off hand's `held_rope(P, T)` made that field's codes
  sparse; held rope is now atoms), the fixture field reached a radix of
  31,188 with `potion(P)`, `key(C)` and pushable class objects
  `imp(obj(O), D)` (potions and keys are atoms now, class objects lying
  in the level are not pushable, and its largest code is 4,054), and a
  pose of four directions and `s(D)` had 8 values and a radix of 29. The
  case budget counts radices, so the fight between runners (victim's off
  hand, hit points and pose raw) was over it with the sparse pose and ran
  the native compiler out of its 1 GB stack in `process_rows/7` (not tail
  recursive, as noted above) at about 60,000 rows; the pose is now 8
  integers (D + 10 while shoved).
- **The fight between runners** with the victim's kit raw (for its rage)
  and the attacker's kit raw (for the attacker's own rage in the rate)
  was 39,674,401,200 entries. Written per class of victim, so that its
  kit is read as two hands, with the attacker's rage and the factions'
  difference as derived keys (arithmetic on lookups in the rate), it
  fits. The key-driven version (`pressed(use, ...)`) waited behind
  `keyed_fight/0` until the game layer's key analysis was fixed on main;
  it is on now (3,375 cases, 3,758,344 table bytes, against 3,359 and
  3,249,192 without it).
- **Constants in a runner's pattern multiply the game layer's states.**
  `me(k(C, pickaxe, N), ...)` in a rule's pattern counts the dominant hand
  as a tested field in `character_keys/6`, and with constants for the
  hands in a dozen rules the runner kind had 196,608 representative
  states and the game stage took minutes. The rules test the constant in
  the body instead (`me(k(C, Kc1, N), ...) :- Kc1 == pickaxe, ...`); the
  stage takes about 6 s.
- **Keys the game layer reports for the runner.** With more than 4,096
  classes of the runner kind the analysis falls back to the fields the
  patterns test, and the runner characters (all four classes) report d,
  g, t, f, q, u and the arrows. Missing: o entirely (taking into and
  dropping from the off hand, `off_keys/2` and `pressed(off, R)`), g for
  the off hand and rope, u for the tools, food, the copper key and
  brewing (only the four keyed blows are listed), and q for reading a
  scroll (a magic user's, so expected for a thief). The keyboard works;
  the viewer's on-screen pad, built from these lists, has no o button.
  Reproduction: `make out/pipeline/model.json` and read
  `game.characters[0].keys`; rule ids there are clause numbers less one
  (`case_info[].clause`).
- **A seventeenth top-level alternative.** The bag written as a kind of
  its own, `cell(bag(S1, S2, S3, M))`, was Pipeline's 17th top-level
  alternative, and the native compiler ran out of its 1 GB stack in
  `rd_units:link_offsets/6` (a findall over the outputs a unit program
  writes) after 427 s at 1.7 GB resident; with two slots (1,280 bag
  states instead of 20,480) it failed the same way, at the same time and
  memory, so the size of the bag was not the cause. Sixteen alternatives
  fit a 4-bit tag, seventeen need 5. The bag is a fixture now,
  `fixed(bag(S1, S2, M))` was tried next. Reproduction: add any 17th
  `cell/1` alternative to Pipeline (commit 1a504e5) and compile natively.
- **A nested product in a union gets sparse codes.** As a fixture,
  `fixture(bag(S1, S2, M)) :- bag_slot(S1), bag_slot(S2), bag_imp(M)`
  (16 x 16 x 5 = 1,280 values) took the fixture field's largest code from
  4,053 to 81,856, and the impulse passing between fixtures (line 1078,
  key `[K, J]`, radices 16 and 81,857) was 1,309,712 entries, over the
  case budget of 2^20 (`case_table_over_budget`, 12 s into the compile).
  The bag is not in the build. Reproduction: add that fixture clause to
  Pipeline at commit 1a504e5.

Met restoring the user's design with the code lowering (2026-12-02;
spec/pipeline-queue.md, "Restored with the code lowering"):

- **The native stack.** The stage report shows stacks of about 1.5 GB
  allocated in the game and code stages, but the build fits SWI-Prolog's
  default 1 GB stack limit (832 s, 2.29 GB resident, against 821 s and
  1.66 GB with `--stack-limit=2g`), so the Makefile is unchanged. Only the
  version with class objects as pushables (below) ran out, of a 2 GB
  stack. The browser's compiler under Node fits as it is (1.32 to 1.54 GB
  resident).
- **A negated pattern test keys a lowered clause on the whole neighbor.**
  With `harmless(bag(_, _, _, _, _, _, _))` among the kinds the runner's
  turn rule unfolds, and `X \= bag(_, _, _, _, _, _, _)` added to that
  rule's body to leave bags to the push rule, the bag case was tabulated
  with every slot a key (671,088,640 entries) and rejected
  (`case_table_over_budget`) instead of being lowered to code under
  `lower(auto)`. Reproduction: add both to the model of this round and
  compile. The model leaves bags out of `harmless/1` and gives thrown
  objects and riders their own bag clauses.
- **A slot test through a helper passes the inference budget.** The bag's
  put rules first tested the earlier slots with `storable(S1)`, ...,
  where `storable(O) :- hand_of(O, _), \+ rope_held(O)`: the clause with
  four tested slots (the fifth put) went past the compile's inference
  budget (`compile_budget_exceeded`, 50,000,000) after 380 s. Testing
  `S1 \== none` (every slot value is none or storable) compiles, each put
  clause one path. Reproduction: the put clause for the fifth slot with
  `storable/1` tests.
- **A nested union in the fixtures still costs code.** Class objects as
  pushables (`pushable(obj(O)) :- class_object(O)`, with `mass/2` and a
  push clause for them) made `imp(obj(O), D)` a fixture and the fixture
  field's codes sparse (31,318); the clauses keyed on a fixture then
  lowered to code with 61 paths each (48 of them, 20,536 paths in all
  against 2,996), planning units took 260 s instead of 28 s, and
  `rd_ir:lower_stmts/3` ran out of the 2 GB stack in the code stage.
  Dense codes for nested unions would let this in. Reproduction: those
  clauses in this round's model.
- **Long units of code raise the certificate.** The fights between
  runners, lowered to code, have 96 paths in one arm; the certified worst
  case rose from 21,329 to 103,285 instructions an attempt (70,524 with
  the impulse field) while the measured mean stayed about 1,500 and the
  largest attempt seen under 2,000.
- **Tools that list the cell type.** `tools/rate_budget.mjs` runs Node
  out of memory on this Pipeline before its first measurement (in an
  `Array.flatMap` over the cell type, which has 573,878,258 states now).
  `tests/test_pipeline.mjs` had listed every code too, and now encodes a
  state from its text instead.
- **The browser's compiler wrote a shorter unfolding report (resolved).**
  `node tests/test_web_compiler.mjs --all` reported Pipeline as "output
  differs": the two modules were byte-identical (8,372,952 bytes), and
  `model.json` differed only in `unfolding`, the compiler's report of the
  helpers it unfolded, where the native compile had 3,718 entries and the
  browser's 3,650. The 68 extra native entries came from 20 clauses (lines
  674, 682, 683, 763, 765, 767, 781, 783, 827, 839, 1096, 1098, 1100,
  1101, 1629, 1631, 1879, 1960, 1961, 2284) unfolded again in the four
  diagonal directions, each with `est. table 0`. Each of them has a runner
  facing the bond's direction, and a runner faces only an orthogonal one,
  so in a diagonal direction the clause cannot fire, and the compiler
  leaves such a clause out before unfolding it (rd_unfold,
  `prune_direction/2`). The test that finds a state pattern illegal was a
  search through `cell/1` bounded by 200,000 inferences, and
  `cell(me(K, H, F, ...))` lists every kit and hit-point count before
  `orth(F)` fails. SWI-Prolog 9.0.4 (native) counts between 1.3 and 3.5
  times as many inferences as the browser's 10.1 for the same search, and
  a search stopped at the limit leaves the tables it was filling
  incomplete, so the next one pays for them again: the native compile ran
  out of budget and kept the 20 clauses, where the browser's finished and
  left them out. (Their estimated table is 0 because no legal state
  matches their patterns, and a single-branch unfolding that does not
  grow the estimate is taken, so they unfolded to the full depth.) The
  pruning comes before the analysis, so `lower(auto)` had no part in it.

  The search is now bounded by a count of steps, 100,000 at most
  (`bounded_true/2`, `bt_solve/4`): it runs through the model's clauses
  without their tables, one step for each clause it enters and each
  answer it gives, and keeps each helper call's answers by the call's
  variant, as a table would, but counted. A search that fails visits
  every branch whatever the order of clauses and answers, so its count
  depends on the model and on the checks before it, which both builds
  make in the same order; one that succeeds keeps the clause either way.
  Each result is kept for the model by the goal's variant. (Calling the
  tabled helpers as they are was tried first: a tabled call on a partly
  bound term fills its table whatever that costs, and the bag of five
  slots in `tests/test_scale.mjs` took 20 s to compile instead of 5.)
  The native compile now leaves out the same 197 clauses in each
  diagonal direction as the browser's, and the pruning takes 0.7 s a
  diagonal direction where it took 1.5. Every other bundled model leaves out the same clauses as
  before. `models/test/prune_budget.pl` reproduces the difference in
  small (a search of 32,400 products, 229,000 inferences native and
  163,000 in the browser) and is in the quick run of
  `tests/test_web_compiler.mjs`.
