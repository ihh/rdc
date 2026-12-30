% Pipeline: a port of the BBC Micro game to local reactions. Collect every
% gem in a maze of rooms and pipes. Walking into spikes or a fire kills
% you; flames wander the halls and burn you (see "hit points"). Two
% kinds of character can play: runners of four classes, and a snake
% (spec/pipeline-snake.md, spec/pipeline-queue.md).
%
% Everything below is a reaction between a cell and one neighbor. No rule
% reaches further than the two cells it rewrites, and nothing teleports:
% pipes do the transporting, wires carry the traps' signals, and a
% runner's objects travel in its own state.
%
% The board is the Moore world, 8 neighbors, directions clockwise from east
% (0 east, 2 south, 4 west, 6 north; the odd ones diagonal). Everything
% but the projectiles keeps to the four orthogonal directions, as in the
% original: headings and ports hold only those (orth/1), and a rule that
% names no direction of its own says dir(D), orth(D). The compiler keeps
% such a rule as one case for the four directions, and leaves the clauses
% that cannot fire on a diagonal out of the diagonal directions' analysis.
%
% --- the runner ------------------------------------------------------------
%
% On foot a runner is me(Kit, HP, Facing, Level, Faction, Impulse).
%
% Kit is k(Class, Dominant, Off, Buff): the runner's class (fighter,
% ranger, thief or magic, a magic user), what its dominant hand holds,
% what its other (off) hand holds, and its buff, four fields (a rule that
% reads only the buff keys on it alone). Each object goes in one hand
% (hand_of/2); the rules that pick objects up keep class objects to their
% class. Rules name the parts in their patterns and test constants in
% their bodies (Kc1 == pickaxe): a constant in a runner's pattern made the
% game layer enumerate a state per combination of them. The buff is
% strength, fire resistance, invisibility, speed or burning (buff/1). The
% two debuffs, berserker rage and poison (debuff/1), live in the off hand:
% catching one clears the buff and loses what that hand held; when the
% debuff comes from something used up in the same reaction (a particle of
% poison gas, a dart, a potion drunk from the floor) the object is put
% down where that thing was, and otherwise it is destroyed. Nothing
% grants a buff while a debuff is held. Only the dominant hand is a weapon.
%
% HP is its hit points (1 to max_hp/1), Level 1 to 4, Faction 0 or 1.
% Facing is the direction it faces; Impulse is none, or the direction D
% it is being shoved (see "pushable runners"; it lands still facing as it
% did).
%
% A runner runs on a clock of pace/1 beats a second and acts at most once
% a beat. The arrows step (or turn the runner to face whatever blocks the
% way); d swaps the dominant hand with the cell in front, o the off hand,
% and g rotates the cell in front through both hands (an object in front
% goes into the hand it belongs in, which puts that hand's object down;
% with bare floor in front it puts down the dominant hand's object, or
% else the off hand's). t throws the dominant hand's object, u uses it
% (with the dominant hand empty, u uses the off hand's object: food, a
% potion, a key), q drinks the potion in front (a magic user reads a
% scroll), and f fires a bow, a quiver or a wand. Facing a bag (see "the
% bag"), d, o and g take from it and put into it.
%
% The objects (hand_of/2): in the dominant hand the pick-axe, a stick, a
% torch (a lit stick), a full or empty bucket, a coil of rope, a bomb and
% the class weapons (a fighter's sword and bow, a ranger's quiver and
% poisoned quiver, a thief's or magic user's dagger, a magic user's wand);
% in the off hand a shield, the copper, brass and iron keys, food, a
% potion of healing or an unidentified potion (any other potion picked up
% is unidentified), the thief's lock-pick set, and held rope (held/3).
% Everything else lies in the level as a cell state: potions of every
% kind (drunk in place, or picked up), scrolls, herbs, treasure and crates
% (see "pushables and crafting"). An object of another class is not
% picked up: to that runner it is an obstacle. A ranger who picks up a bow
% gets a quiver.
%
% A pick-axe turns a straight pipe segment in front (kept, 2 failures in
% 10) and breaks the wall in front into floor (used up); the outer rock
% does not break. A blade (pick-axe, sword, dagger) cuts a tree into a
% stick and a bush into a herb, and cuts rope. A full bucket puts out the
% flame or fire in front and becomes an empty bucket; an empty bucket
% fills from a puddle or a drain. A stick held to a flame or a fire is a
% torch, which lights the flammable fixture in front (kept), or sets off
% a bomb. A fighter fires its bow (it comes with arrows, and one shot in
% ten uses it up), a ranger its quiver or poisoned quiver (darts, which
% poison; one in ten uses it up), a magic user its wand (one in twenty).
% A magic user's full bucket used on a herb brews a potion.
%
% --- pushing --------------------------------------------------------------
%
% Light pushables (potions, herbs, scrolls, treasure, and bags) are
% pushed by any runner; barrels, crates, stone
% blocks and pulleys only by a strong one (strength or berserker rage).
% The push gives the object an impulse (as in pusher.pl); it moves if the
% cell beyond is floor; the runner stays put, and its next step takes it
% into the gap. Each heavy push may wear strength off, more likely for a
% heavier object (push_wear/2). An impulse that meets another pushable
% object passes on to it with chance p = min(1, 2 m1 / (m1 + m2)) (1 - mu),
% as velocity passes from mass m1 to m2 in an elastic collision, less the
% floor's friction mu; with chance 1 - p it fizzles.
%
% --- pipes -----------------------------------------------------------------
%
% Pipe segments are pipe(h) (horizontal), pipe(v) (vertical) and pipe(j)
% (a junction box). Walking into a straight segment along its axis, or into
% a junction from any side, puts the runner into the pipe as
% pp(S, Kit, HP, Level, Faction, D): segment S holding it, heading D (S is
% h, v, j, or jl and jb for a junction in the traversal states left_tried
% and both_tried below; a straight segment's rider heads along its axis,
% rides/2). A runner keeps its objects, hit points, level and faction but
% loses its buff and lets go of any rope; a poisoned, burning or berserk
% runner cannot enter. In the pipe it runs on the faster pipe clock,
% pipe_pace/1, taking one cell a beat.
%   - in a straight segment: the cell ahead must be a junction or a
%     straight segment along the way, with no rider in it, and the rider
%     moves there (a straight segment across the way bounces it); floor (or a gem
%     or a puddle) ahead lets it out, on foot; spikes, a flame or a fire
%     ahead kill; anything else reverses D (a bounce).
%   - entered, in a junction: the cell to the left (of D) must be the
%     straight segment aligned with the left direction, and the rider
%     turns left into it; otherwise T becomes left_tried.
%   - left_tried: the same to the right; otherwise T becomes both_tried.
%   - both_tried: the cell ahead must be the straight segment aligned with
%     D, and the rider goes on into it; otherwise D reverses and T stays
%     both_tried, so the next beat tries the way it came.
% Each failed attempt is a change of state, which costs a beat of the
% clock, so a junction holds the rider for one to three beats. A junction
% whose four neighbors all fail holds it for good: a trap.
%
% A lone snake's head (see "the snake") rides the pipes the same way, as
% ph(S, T, Len, O, D), carrying its stored length Len and its object O, and
% leaves them as a lone head again.
%
% --- traps -----------------------------------------------------------------
%
% An eye, eye(D, N, Phase), sits in a wall and watches its neighbors. When
% a runner on foot stands next to it the eye sends a pulse into the wire
% cell in direction D, at most N times; it fires again only after the cell
% it watches is bare floor again. A wire, wire(D, S), is a wall cell
% pointing at the next wire (D), carrying a pulse (on) or not (off). A
% pulse passes from each wire to the one it points at. The last wire points
% at a gate cell: a pulse arriving there turns bare floor into bars (the
% gate shuts) and bars into floor (it opens). A pulse waits while anything
% else (a runner, say) stands in the gate. The wire is the chain of
% pointers from the eye to the gate, as a snake's body is (snake.pl), so the
% eye and the gate need not be near each other.
%
% --- flames, fire and water --------------------------------------------------
%
% A flame, m(D), runs on its own clock and follows the original's pattern:
% it moves forward while it can, and turns left when something blocks it.
% It burns a runner it moves into, and goes out in a puddle.
%
% Wooden walls, crates, barrels, herbs, scrolls and plants burn. A flame or
% a burning cell next to one sets it alight, at a rate proportional to the
% number of burning neighbors, as fire(K) for a burning K; it burns for
% burn_time/1 seconds or so (its clock, gamma shape 10), lighting its
% neighbors, and burns out to floor, which opens a way through. A full
% bucket puts it out and leaves the fixture as it was. Dry snake segments
% catch too, but burn as live segments (see "the snake").
%
% A puddle is water on the floor. Walking into one splashes it away. A
% drain is a wall cell that soaks up the puddles next to it and puts new
% ones down on the floor next to it now and then, so water comes and goes
% near drains, and an empty bucket fills at a drain or a puddle.
%
% --- the snake -------------------------------------------------------------
%
% The second character is a snake, built as a polymer: a chain of segments
% sn(In, Out, L, W, Pu, N) joined by bonds (bond_dir/4), each segment's in port
% pointing at the one behind it and its out port at the one ahead, so the
% two ports of a bond point at each other and the viewer draws the chain.
% L is a stored unit (0 or 1), W is dry, wet or burning, Pu a pulse
% from the tail (see "snake senses") and N neck or body (see "neck and
% body"). The front of the chain is the head,
% hd(In, Mode, S, O, Wh), its in port pointing back at the last segment (it
% faces the other way), Mode go or stall, S its stored length (or, below
% 0, its tail-proximity points), O the one object it carries and Wh dry
% or wet. A lone head, with no body, is lh(Face, Mode, S, O), Mode go or
% fumble, and always dry. Head and tail run on clocks of the same pace.
%
% The snake moves by the slithering-snake move, and only by it (no segment
% moves on its own): the head steps into the cell ahead and the cell it leaves becomes a segment, and the
% tail, the segment whose in port is null, contracts a cell a beat. A step
% with S > 0 lays a segment holding a unit (L = 1) and takes one from S; a
% tail holding a unit spends its beat dropping it, so the snake grows a
% cell for each unit. In the doubling range S halves with chance 2/S a step,
% so the units laid average S. A head steps forward on its own; a side
% arrow turns it. An object ahead it deals with in place, taking a beat:
% it picks up a key or a tool with nothing in its mouth, swallows food,
% and destroys any other object (gulp/5); then it steps on. It scores gems
% and smashes through an unlocked door (a locked one stops it). A step
% into a puddle, or any step of a wet head, lays a wet
% segment, which does not burn. A neck segment (its own or another
% snake's), a head, spikes, a flame, a fire or plasma kill it; a body
% segment it splices into, or crashes on (see "neck and body").
%
% Anything else in its way stalls it: the head stays put, its tail
% contracting a cell a beat, and it counts the beats into S: one a beat up
% to 2^N = 16 (bunch_n/1), then doubling at a rate of 1/(S - 1) beats (on
% average S beats, an approximate counter) up to 2^(N+K) = 64 (bunch_k/1).
% The tail removes a cell a beat while the head counts one, so S tracks the
% length absorbed with no signal from tail to head, and a snake longer than
% 64 loses the rest. When the tail contracts into the stalled head the head
% is lone, one cell holding S and its object.
%
% A lone head steps the way of any arrow, laying the tail behind it (which
% costs a unit of S), so it regrows to S + 1 cells; with S = 0 it dies on
% its next beat. Blocked, it turns to face the way. Only a lone head enters
% a pipe (a moving head stalls at one), and it rides the pipe as a single
% cell, coming out lone. Only a lone head throws (t) and uses (u) its
% object; a kept object that fails leaves it fumbling
% for the beat. The snake starts as a lone head holding start_length/1
% units.
%
% A dry segment next to a flame, a fire or a burning segment catches fire
% and is a burning segment, still bonded, with its ports and its unit. It
% sets its dry neighbors burning, so the burning runs along the body and
% across coils and lights flammable fixtures. Against a wet segment it goes
% dry (the wet one stays wet, and never catches). On its own it goes out at
% burn_out/1 a second, and flares into real fire, fixed(fire(snake)), at
% flare/1 a second, releasing its bonds (release(home)), so its partners'
% ports become null at once (the head's on its next beat): the part toward
% the head gains a tail and goes on, and the part behind is headless. A
% dry head next to a fire, a burning segment or plasma dies; a wet one
% dries instead.
%
% Death throes, after the nematode game's: a head that dies leaves a skull,
% fixed(dead), and keeps its bonds. A segment whose out port points at the
% skull or at a doomed cell becomes doomed, fixed(doom(0)), at
% doom_rate/1, about 60 a second, so the doom ripples from the skull down
% to the tail; so does a segment whose out port is null, the front of a
% headless piece. A doomed cell flickers red and black through doom(0) to
% doom(5) on a fast clock (doom_phase/1, 0.04 s a phase), bursts, throws a
% few fragments onto the floor around it and becomes a fragment itself.
% Fragments wander at about 12 cells a second and fade at 2.5 a second.
%
% --- projectiles -------------------------------------------------------------
%
% A projectile, pj(Kind, Mode, A, T), flies over the floor along any of the
% 8 directions and falls to the floor at pj_decay/1 a second. A ray is a
% photon (models/test/photons.pl), a bres a line follower with a program of
% two steps (models/test/bresenham.pl, slopes 1:2 and 2:1 as well as
% straight). Both bounce
% off walls the photon's way, stalling and looking at two cells (a line
% follower blocked on an orthogonal step reflects at once), put out a
% flame they fly into, and hit a runner they fly into.
%
% --- directed walls ----------------------------------------------------------
%
% A castle wall, fixed(dw(Kind, N)), carries its outward normal N, any of
% the 8 directions; outer and inner walls differ only in how their diagonal
% pieces are drawn (rounded and pointed). A projectile or a moving snake
% head that meets one reflects off it in that single pair reaction, from
% the normal, with no stall and no looks; the old undirected walls stay as
% they were.
%
% --- fixtures, and the size of the tables ------------------------------------
%
% Everything that stays where it is until something acts on it (walls,
% gems, spikes, crates, doors, guilds, objects lying on the floor, eyes,
% wires, drains and burning fixtures) is a fixture, fixed(K), and so are
% the debris of the death throes, whose fragments wander but block like a
% wall, and a pushed object in motion, fixed(imp(K, D)) (which made room
% for rope among the 16 top-level kinds). The grouping is for
% the compiler. A rule that looks at whatever is next to it would otherwise
% be tabulated over every neighbor state, and the runner's states run into
% the hundreds of thousands. Such rules call helpers like harmless/1 below
% instead, which list the kinds of state by pattern, one clause each; the
% compiler unfolds the call into one case per kind, keyed on the few
% fields that case reads (it unfolds at most 16 clauses at a time). With
% the fixtures as one kind, a rule that treats them alike takes one case
% where it would take twenty. A rule that ignores its neighbor leaves it a
% free variable, which is one case for every neighbor. A rule whose source
% state is a variable would make the game layer's per-state tables key on
% whole states, so the pipe rules are written out once for each rider.
% The top-level kinds are kept to 16, which keeps the compiled dispatch on
% both cells' kinds.
%
% --- what is left out --------------------------------------------------------
%
% Gems are collected by walking into them, as in gems.pl, not carried. A
% junction never lets the runner out onto floor. There is one hand-made
% level and no lives; the level generator (the last step of
% spec/pipeline-snake.md) is not built. Food is placed in the level, not
% grown.

world(moore).                               % directions clockwise from east: 0 east, 1 south-east, 2 south, ...
% clauses whose tables would grow with the fields they read (the fights
% between runners read both kits, facings and hit points; the bag's rules
% read its six slots) are lowered to code (docs/compiler.md, "The code lowering");
% the viewer's compiler reads the option too
compile_option(lower(auto)).
% Everything but the projectiles keeps to the four orthogonal directions,
% 0 east, 2 south, 4 west and 6 north (y down): their states hold only
% those, and every rule that names no direction of its own acts only along
% them, dir(D), orth(D).
orth(D) :- is_orthogonal(D).

% --- parameters -------------------------------------------------------------

% the runner's fields (spec/pipeline-queue.md, "Hands, classes, pushable
% crafting"; the clauses whose tables would grow with them are lowered to
% code, compile_option(lower(auto)) below)
max_hp(8).
hp(H) :- max_hp(M), between(1, M, H).
level(L) :- between(1, 4, L).
faction(0). faction(1).
class(fighter). class(ranger). class(thief). class(magic).
% a runner's impulse: none, or the direction it is being shoved (see
% "pushable runners"), a field of its own beside the way it faces
runner_imp(none).
runner_imp(D) :- orth(D).

% the objects carried, and the hand each goes in (dom: dominant, off: the
% other hand; each object goes in one, which keeps the kit at hundreds of
% values where objects in either hand made thousands)
hand_of(pickaxe, dom). hand_of(stick, dom). hand_of(torch, dom).
hand_of(water, dom). hand_of(bucket, dom). hand_of(coil, dom).   % (water: a full bucket)
hand_of(sword, dom). hand_of(bow, dom). hand_of(quiver, dom).
hand_of(dagger, dom). hand_of(wand, dom). hand_of(bomb, dom). hand_of(poison_quiver, dom).
hand_of(shield, off). hand_of(copper_key, off). hand_of(brass_key, off). hand_of(iron_key, off). hand_of(food, off).
hand_of(lockpick, off). hand_of(health, off). hand_of(unknown, off).
hand_of(A, off) :- held(_, _, A).
object(O) :- hand_of(O, _).
rope_place(end). rope_place(middle).
rope_held(A) :- held(_, _, A).
% held(Place, Tension, A): held rope at an end or in the middle, loose or
% taut, is the object A in the off hand (atoms: a term held_rope(P, T)
% among the atoms made the field's codes sparse, and the tables keyed on
% the kit two and a half times as large)
held(end, loose, held_end_loose). held(end, taut, held_end_taut).
held(middle, loose, held_middle_loose). held(middle, taut, held_middle_taut).
swung(back(D)) :- orth(D).
% the class objects, and the classes that hold them
class_object(sword). class_object(bow). class_object(quiver). class_object(poison_quiver).
class_object(dagger). class_object(wand). class_object(lockpick).
belongs(sword, fighter). belongs(bow, fighter).
belongs(quiver, ranger). belongs(poison_quiver, ranger).
belongs(dagger, thief). belongs(dagger, magic). belongs(lockpick, thief).
belongs(wand, magic).
usable(C, O) :- class(C), object(O), ( class_object(O) -> belongs(O, C) ; true ).
% the buffs, in a field of their own, and the debuffs, held in the off hand
% (a runner has at most one buff and at most one debuff; catching a
% debuff clears the buff, and nothing grants a buff while a debuff is held)
buff(strength). buff(fireres). buff(invis). buff(speed). buff(burning).
debuff(berserk). debuff(poisoned).
status(S) :- buff(S).
status(S) :- debuff(S).
% the kit: class, dominant hand, off hand, buff (four fields, a product:
% a rule that reads only the buff keys on it alone)
kit(k(C, D, N, B)) :- class(C), dom_held(D), off_held(N), buffed(B).
dom_held(none). dom_held(O) :- hand_of(O, dom).
off_held(none). off_held(O) :- hand_of(O, off). off_held(S) :- debuff(S).
buffed(none). buffed(B) :- buff(B).
% holds/3 lists what a class may hold
holds(C, _, none) :- class(C).
holds(C, H, O) :- hand_of(O, H), usable(C, O).
holds(C, off, S) :- class(C), debuff(S).
% what the off hand holds, as tests on the kit
free(N) :- off_held(N), \+ rope_held(N).   % holding no rope
holding(N, P, T) :- held(P, T, N).
calm(N) :- off_held(N), \+ debuff(N).     % no debuff

% what may happen on one beat of a runner's clock, as chances: a buff
% wears off, a debuff costs a hit point or wears off (see "hit points");
% a fast runner has twice the beats, so speed wears off at half the chance
wears_off(strength, 0.01).
wears_off(fireres, 0.008). wears_off(berserk, 0.008). wears_off(invis, 0.008).
wears_off(speed, 0.004).
wears_off(burning, 0.05). wears_off(poisoned, 0.025).
bleeds(burning, 0.16). bleeds(poisoned, 0.08).
% the chance a push of each heavy mass wears strength off
push_wear(runner, 0.3). push_wear(barrel, 0.1). push_wear(crate, 0.2). push_wear(block, 0.4). push_wear(pulley, 0.4).
toxic(poison(dense), 3.0). toxic(poison(light), 1.5). toxic(venom, 1.5).   % poisoning a runner next to it, per bond
scorch_hp(3).                               % a flame's damage (fire resistance: 1; a berserker takes one less)
plasma_hp(2).                               % plasma's damage, per contact (fire resistance halves it)
plasma_rate(6.0).                           % plasma hurting a runner next to it, per bond
plasma_kill(1.0).                           % and killing it outright (not with fire resistance), per bond
eye_pulses(2).                              % the most pulses an eye can hold
throw_range(3).                             % cells a thrown object can fly
arrow_hit(0.5).                             % the chance an arrow flying into a runner wounds it
arrow_hp(2).                                % and what the wound costs (a berserker takes one less)

pace(6).                                    % the runner's steps a second
pipe_pace(10).                              % cells a second in a pipe (and a shoved runner's)
flame_pace(2).                              % a flame's steps a second
% once a beat's delay is over, a clocked cell acts at a hundred times its
% pace, so it keeps time with its clock (snake.pl's beat_rate)
beat(R) :- pace(P), R is 100 * P.
pipe_beat(R) :- pipe_pace(P), R is 100 * P.
flame_beat(R) :- flame_pace(P), R is 100 * P.
fast(30).                                   % impulses, pulses and flights: no clock

% fire and water
flammable(wood). flammable(crate). flammable(barrel). flammable(herb). flammable(scroll).
flammable(K) :- plant(K).
ignite_rate(6.0).                           % a flame or a fire lighting a flammable neighbor, per bond
burn_time(2.0).                             % mean seconds a fixture burns
burn_out(0.5).                              % a burning snake segment going out (back to dry), a second
flare(0.3).                                 % a burning segment flaring into real fire, a second
quench_rate(6.0).                           % a burning segment drying against a wet one, per bond
drain_fill(0.1).                            % a drain putting a puddle on a floor neighbor, per bond
drain_soak(0.1).                            % a drain soaking up a neighboring puddle, per bond

% gases (see "gases"): gaseous(Kind, Birth, Death, Diffuse, Mass), rates a
% second (birth and diffusion per floor neighbor), and the kinds that pass
% through other gases (passes_gas/1)
gaseous(steam, 3, 13, 8, 0.02).             % water vapor
gaseous(poison(dense), 1.1, 5, 1.5, 0.2).   % a heavy poison gas that lingers
gaseous(poison(light), 3, 13.5, 8, 0.05).   % a light one that spreads and thins fast
gaseous(fumes, 2, 9, 4, 0.08).              % flammable fumes
gaseous(plasma, 3, 20, 10, 0.01).           % burning gas: hot, brief
gaseous(venom, 3.5, 12, 6, 0.06).           % a snake's breath: poison, and flammable
gaseous(wind(D), 1, 2.5, 1, 0.01) :- orth(D).   % wind blowing toward D: it drifts that way (see "wind")
passes_gas(steam). passes_gas(poison(light)). passes_gas(plasma).
flammable_gas(fumes). flammable_gas(venom).
vented(fumes). vented(poison(dense)). vented(poison(light)).
vented(wind(D)) :- orth(D).                  % (a fan)
vent_rate(0.5).                             % a vent puffing gas onto a floor neighbor, per bond
boil_rate(1.0).                             % a fire boiling a neighboring puddle into steam, per bond
gas_ignite(40.0).                           % flammable gas catching from a burning neighbor, per bond (fast, so a cloud goes up at once)

% the snake
snake_pace(6).                              % the snake's steps a second
snake_beat(R) :- snake_pace(P), R is 100 * P.
bunch_n(4).                                 % stored length counts one a beat up to 2^4 = 16,
bunch_k(2).                                 % then doubles twice, to 2^6 = 64
start_length(3).                            % what a new snake has stored
food_units(4).                              % what food adds to the stored length
head_drying(0.2).                           % the chance a wet head dries with a step
pulse_emit(1).                              % the segment ahead of the tail taking up a pulse, a second
pulse_rate(60).                             % a pulse passing on or dying, a second
pulse_pass(0.5).                            % the chance a segment passes a pulse on (q)
point_fade(0.01).                           % the chance a tail-proximity point fades with a step
long_shove(0.8). short_shove(0.3).          % a push a beat succeeding, in a snake that is not short and one that is
long_bite(1.0). short_bite(0.3).            % a bite tried at a runner in front, a beat (it lands as "combat" says)
bite_hp(2).                                 % what a bite costs (a berserker takes one less)
neck_decay(0.25).                           % a neck segment turning into body, a beat (only from the neck's tail end)
pulse_spend(0.1).                           % the chance a pulse that turns neck into body is used up
splice_link(3000).                          % a spliced neck linking to the body's head side (faster than a tail's beat, 600 a second)

% the death throes
doom_rate(60).                              % a segment behind a skull or a doomed cell becoming doomed
doom_phase(0.04).                           % seconds a doomed cell spends in each of its six phases
doom_beat(R) :- doom_phase(T), R is 100 / T.
throw_frag(30).                             % a burst throwing a fragment onto a floor neighbor, per bond
burst_end(40).                              % a burst becoming a fragment itself
frag_step(3).                               % a fragment's random walk, per bond (12 a second in the open)
frag_decay(2.5).                            % a fragment fading to floor

% projectiles
pj_speed(12).                               % a projectile's steps a second
pj_scan(60).                                % each of a stalled projectile's two looks, a second
pj_decay(0.5).                              % a projectile falling to the floor, a second (2 s of flight on average)

% pushing: masses, and the floor's friction. Heavy pushables need a strong
% runner; light ones (light/1) any runner. (A class object lying in the
% level is an obstacle to a runner of another class, not a pushable: as
% a pushable, obj(O) inside imp(K, D) gave the fixture field 31,318 codes,
% and the code stage ran out of room; see spec/pipeline-next.md.)
heavy(barrel). heavy(crate). heavy(block). heavy(pulley).
light(herb). light(scroll). light(A) :- potion_cell(_, A).
light(coins). light(jewel).
% (written out flat: the compiler does not unfold a helper that only
% calls another helper, and keys the rule on the whole neighbor)
pushable(barrel). pushable(crate). pushable(block). pushable(pulley).
pushable(herb). pushable(scroll).
pushable(strength_potion). pushable(fireres_potion). pushable(invis_potion). pushable(speed_potion). pushable(health_potion). pushable(unknown_potion).
pushable(coins). pushable(jewel).
mass(barrel, 1). mass(crate, 2). mass(block, 4). mass(pulley, 4).
mass(herb, 1). mass(scroll, 1). mass(coins, 1). mass(jewel, 1).
mass(strength_potion, 1). mass(fireres_potion, 1). mass(invis_potion, 1). mass(speed_potion, 1). mass(health_potion, 1). mass(unknown_potion, 1).
friction(0.1).
% potions lying in the level (drunk in place with q; see "potions")
potion_kind(strength). potion_kind(fireres). potion_kind(invis). potion_kind(speed).
potion_kind(health). potion_kind(unknown).
% treasure, and what it is worth to a guild
treasure(coins, 1). treasure(jewel, 4).
% food lying in the level: diverse, but food once picked up
food_kind(apple). food_kind(bread). food_kind(feast).
% doors and keys: each kind of door has a key, carried in the off hand
door_kind(copper). door_kind(brass). door_kind(iron).
key_of(copper_key, copper). key_of(brass_key, brass). key_of(iron_key, iron).
% the cells of the pushables named by a kind: atoms, so that the field of
% fixtures stays dense (a pushable term potion(P) inside imp(K, D) made
% its codes run to 31,188 for a few hundred values)
potion_cell(strength, strength_potion). potion_cell(fireres, fireres_potion). potion_cell(invis, invis_potion).
potion_cell(speed, speed_potion). potion_cell(health, health_potion). potion_cell(unknown, unknown_potion).
door_state(locked). door_state(unlocked).
door_state(back(D)) :- orth(D).             % displaced by a runner; its frame is toward D
% guilds: a fixture per class holding credit (see "treasure and guilds")
credit_cap(8).
level_cost(1, 2). level_cost(2, 4). level_cost(3, 6).   % credit to go up from a level

% the chance that a use works; a failure still costs the beat
odds(pickaxe, 0.8).                         % a pick-axe that fails is kept
odds(O, 1) :- object(O), O \== pickaxe.
% odds(O, N, Q): with N in the off hand; a berserker's pick-axe never fails
odds(pickaxe, berserk, 1).
odds(O, N, Q) :- odds(O, Q), holds(thief, off, N), \+ ( O == pickaxe, N == berserk ).
failed(pickaxe, pickaxe).                   % what is left in hand after a failure

% --- states -------------------------------------------------------------------

cell(floor).
cell(puddle(T)) :- terrain(T).                         % water on the floor, over terrain T
cell(ground(T)) :- terrain(T), T \== earth.           % bare ground other than earth (see "terrain")
cell(fixed(K)) :- fixture(K).
cell(pipe(S)) :- segment(S).
fixture(imp(K, D)) :- pushable(K), orth(D).       % a pushable object pushed toward D
cell(m(D)) :- orth(D).                            % a flame heading D
cell(fly(O, D, N)) :- throwable(O), orth(D), throw_range(K), between(1, K, N).
cell(me(K, H, F, L, Fa, M)) :- kit(K), hp(H), orth(F), level(L), faction(Fa), runner_imp(M).

cell(gas(K, earth)) :- gaseous(K, _, _, _, _).   % (gases keep to bare earth: the field is always earth, see "terrain")                % a particle of gas
cell(pp(S, K, H, L, Fa, D)) :- rides(S, D), ridden(K), hp(H), level(L), faction(Fa).   % (the segment and the traversal state as one field: jl and jb a junction left_tried and both_tried)
% a rider's segment and heading: along a straight segment's axis, any way in a junction
rides(h, 0). rides(h, 4). rides(v, 2). rides(v, 6).
rides(S, D) :- member(S, [j, jl, jb]), orth(D).
% what a rider carries: no buff, no rope
ridden(k(C, D, N, none)) :- class(C), dom_held(D), calm(N), \+ rope_held(N).
cell(hd(I, M, S, O, Wh, earth)) :- orth(I), tied_mode(M), head_count(S), mouth(O), soak(Wh).   % (the snake keeps to bare earth, see "terrain")   % the snake's head
head_count(S) :- stored(S).
head_count(S) :- near(S).
cell(lh(F, M, S, O, earth)) :- orth(F), lone_mode(M), stored(S), mouth(O).   % a lone head
cell(sn(I, O, L, W, Pu, N, G)) :- sport(I), sport(O), ( I == null ; I \== O ), between(0, 1, L), wetness(W), between(0, 1, Pu), part(N), G = earth.   % a segment of a snake
cell(ph(S, T, Z, O, D)) :- traversal(S, T), stored(Z), mouth(O), orth(D).   % a lone head in a pipe
cell(pj(K, M, A, T, earth)) :- pj_kind(K), pj_mode(M), direction(A), pj_turn(K, T).   % (projectiles too)   % a projectile, in any of the 8 directions

fixture(wall). fixture(rock). fixture(gem). fixture(spikes).
fixture(dead). fixture(bars). fixture(wood). fixture(drain).
fixture(lamp).                                         % a lamp: a fixed light
fixture(K) :- plant(K).                                % trees and bushes (see "day and night")
fixture(window).                                       % a window in an outer wall, letting daylight in
fixture(K) :- debris(K).                               % the death throes: doom(N), burst, frag
fixture(vent(K)) :- vented(K).                         % a crack in the rock puffing out gas K
fixture(dw(K, N)) :- wall_kind(K), direction(N).       % a directed castle wall, outward normal N
fixture(K) :- heavy(K).
fixture(K) :- light(K).
fixture(fire(K)) :- burns(K).                          % a burning fixture or snake segment
fixture(obj(O)) :- droppable(O).                       % an object lying on the floor
fixture(food(K)) :- food_kind(K).                      % food lying on the floor
fixture(door(K, S)) :- door_kind(K), door_state(S).
fixture(guild(C, Cr)) :- class(C), credit_cap(M), between(0, M, Cr).
fixture(wire(D, S)) :- orth(D), pulse(S).
fixture(eye(D, N, Ph)) :- orth(D), eye_pulses(K), between(0, K, N), phase(Ph).
cell(rope(K, I, O, T)) :- rope_kind(K), rport(I), rport(O), tension(T), ( I == null ; I \== O ).   % a unit of rope (see "rope")
cell(bag(S1, S2, S3, S4, S5, S6, M)) :- bag_slot(S1), bag_slot(S2), bag_slot(S3), bag_slot(S4), bag_slot(S5), bag_slot(S6), bag_imp(M).   % a bag (see "the bag"; any slots, though only a queue filled from S1 is reached)

segment(h). segment(v). segment(j).
traversal(h, entered). traversal(v, entered).
traversal(j, entered). traversal(j, left_tried). traversal(j, both_tried).
pulse(off). pulse(on).
pj_kind(ray). pj_kind(dart). pj_kind(bres).
ray_kind(ray). ray_kind(dart).
wall_kind(outer). wall_kind(inner).
pj_mode(go). pj_mode(stall). pj_mode(open). pj_mode(seen).
pj_turn(ray, 0). pj_turn(dart, 0).
pj_turn(bres, T) :- member(T, [0, 1, 7]).
phase(armed). phase(seen). phase(spent).
wetness(dry). wetness(wet). wetness(burning).
soak(dry). soak(wet).                            % whether a snake's head is wet
debris(doom(N)) :- between(0, 5, N).
debris(burst).
debris(frag).
% rope (see "rope"): the units of a rope
tension(loose). tension(taut).
rope_kind(line). rope_kind(end). rope_kind(sheave).
rport(null).
rport(D) :- direction(D).                   % (rope bonds in all 8 directions)
% a head with a body behind it goes, is stalled, or veers left or right on
% its next step (bounced off a directed wall); a lone head goes or fumbles
tied_mode(go). tied_mode(stall). tied_mode(veer(left)). tied_mode(veer(right)).
lone_mode(go). lone_mode(fumble).
port(null).
port(D) :- orth(D).
% a segment's ports: any of the 8 directions (a splice bonds diagonally,
% see "neck and body"); a head's in port stays orthogonal
sport(null).
sport(D) :- direction(D).
part(neck). part(body).                % a segment is neck or body (see "neck and body")
tied(D) :- orth(D).                    % a port that holds a bond
facing(I, F) :- back(F, I).                 % a head faces away from its in port
% the snake's stored length: 0 to 2^N one at a time, then 2^(N+1) to
% 2^(N+K) by doubling
stored(S) :- linear_top(L), between(0, L, S).
stored(S) :- doubled(S).
% a head that has nothing stored counts tail-proximity points instead, as
% negative values of the same field: -1 and -2 (see "snake senses")
near(-1). near(-2).
short(S) :- near(S).
linear_top(L) :- bunch_n(N), L is 2 ^ N.
doubled(S) :- bunch_n(N), bunch_k(K), between(1, K, J), S is 2 ^ (N + J).

% objects on the floor: what is put down (droppable/1, and dropped/2: the
% cell left where an object is put down), and what a runner of class C
% takes from a cell (taken/3)
droppable(O) :- object(O), \+ rope_held(O), \+ member(O, [food, health, unknown]).
throwable(O) :- hand_of(O, dom).
dropped(food, fixed(food(bread))).
dropped(health, fixed(health_potion)).
dropped(unknown, fixed(unknown_potion)).
dropped(O, fixed(obj(O))) :- droppable(O).
put_down(none, floor).
put_down(O, Y) :- dropped(O, Y).
taken(C, fixed(obj(O)), O2) :- droppable(O), usable_as(C, O, O2).
taken(C, fixed(food(K)), food) :- class(C), food_kind(K).
% a potion picked up: healing stays healing, any other is unidentified
carried_potion(health, health).
carried_potion(P, unknown) :- potion_kind(P), P \== health.
% usable_as(C, O, O2): a runner of class C picking up O holds O2 (a ranger
% takes a bow as a quiver)
usable_as(ranger, bow, quiver).
usable_as(C, O, O) :- usable(C, O).
takes(C, O) :- usable(C, O).
takes(ranger, bow).
% what a snake can hold in its mouth: the copper key, a pick-axe, a
% stick, buckets and a torch, at most 8 values in 3 bits (a fourth
% bit doubled the clock bounds' tables of the head; see spec/pipeline-next.md,
% "Compiler notes")
mouth(none).
mouth(copper_key). mouth(pickaxe). mouth(stick). mouth(water). mouth(bucket). mouth(torch).

% list helpers (the allowed builtins have no append/3)
snoc([], X, [X]).
snoc([Y|T], X, [Y|T2]) :- snoc(T, X, T2).

% the snake's bonds: every segment's in port points at the segment behind
% it (toward the tail) and its out port at the one ahead (toward the head);
% the head has only an in port, and a lone head none
bond_dir(b, sn(I, _, _, _, _, _, _), I, in).
bond_dir(b, sn(_, O, _, _, _, _, _), O, out).
bond_dir(b, hd(I, _, _, _, _, _), I, in).
bond_type(b, snake).
% the rope's bonds, the pair r: in ports toward the end tied to an object,
% out ports toward the runner
bond_dir(r, rope(_, I, _, _), I, in).
bond_dir(r, rope(_, _, O, _), O, out).
bond_type(r, rope).

% kinds of neighbor, by pattern (see "fixtures" above)
harmless(fixed(imp(_, _))). harmless(fly(_, _, _)).    % moving, but not a flame
harmless(rope(_, _, _, _)).
harmless(me(_, _, _, _, _, _)). harmless(pp(_, _, _, _, _, _)).
harmless(hd(_, _, _, _, _, _)). harmless(lh(_, _, _, _, _)). harmless(sn(_, _, _, _, _, _, _)). harmless(ph(_, _, _, _, _)).
harmless(pj(_, _, _, _, _)).
% lethal(X, B): what kills a runner with buff B who walks in (a flame
% hurts instead, see "hit points")
lethal(fixed(spikes), B) :- buffed(B).
lethal(fixed(fire(_)), B) :- buffed(B), B \== fireres.
lethal(gas(plasma, _), B) :- buffed(B).

% --- directions ---------------------------------------------------------------

key_dir(right, 0). key_dir(down, 2). key_dir(left, 4). key_dir(up, 6).
left(D, L) :- orth(D), L is (D + 6) mod 8.   % a quarter turn anticlockwise (directions run clockwise)
right(D, R) :- orth(D), R is (D + 2) mod 8.
back(D, B) :- is_opposite(B, D).
horizontal(0). horizontal(4).
vertical(2). vertical(6).
aligned(h, D) :- horizontal(D).
aligned(v, D) :- vertical(D).
enters(S, D) :- aligned(S, D).              % from floor: along a straight segment's axis
enters(j, D) :- orth(D).               % or into a junction from any side

% --- walking ------------------------------------------------------------------

% Each arrow is read by the clauses below on the bond in its direction, at
% the runner's beat rate. (The rules do not test the impulse, and copy it:
% an arrow held while shoved steers the runner, which then faces the
% arrow's way and is still shoved.)
arrow(D, R) :- key_dir(K, D), beat(B), key(K, G), R = B * G.
% the arrow's rate times the chance Q of one outcome
arrow(D, Q, R) :- key_dir(K, D), beat(B), key(K, G), BQ is B * Q, R = BQ * G.

% A step is a beat of the runner's clock, so what a beat may do to its
% buff or hit points (fate/5, see "hit points") happens with the step.
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + X => X + me(k(C, D, N2, Bf2), H2, Dr, L, Fa, Mi) @ R :- dir(Dr), free(N), pace_into(X, Qp), swap, fate(N, Bf, H, N2, Bf2, H2, Q0), Q is Q0 * Qp, arrow(Dr, Q, R).   % (a thin gas it walks into is scattered)
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + X => me(k(C, D, N, Bf), H, Dr, L, Fa, Mi) + X @ R :- dir(Dr), free(N), slowed_into(X, Q), reset_clock(home), arrow(Dr, Q, R).   % (slowed by its terrain: the beat goes by)
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + puddle(T) => Y + me(k(C, D, N2, Bf2), H2, Dr, L, Fa, Mi) @ R :- dir(Dr), free(N), under(T, Y), swap, wetted(Bf, Bf1), fate(N, Bf1, H, N2, Bf2, H2, Q), arrow(Dr, Q, R).   % (water puts out burning)
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + fixed(gem) => floor + me(k(C, D, N2, Bf2), H2, Dr, L, Fa, Mi) @ R :- dir(Dr), free(N), swap, gain(gems, 1), fate(N, Bf, H, N2, Bf2, H2, Q), arrow(Dr, Q, R).
me(k(_, _, N, Bf), H, _, _, _, _) + X => fixed(dead) + X @ R :- dir(Dr), open(X), fatal(N, Bf, H, Q), remove(source), arrow(Dr, Q, R).
me(k(C, D, N, Bf), H, F, L, Fa, _) + pipe(S) => floor + pp(S, k(C, D, N2, none), H, L, Fa, Dr) @ R :- dir(Dr), enters(S, Dr), boards(N, N2), Bf \== burning, swap, arrow(Dr, R).   % (every buff gone, any rope let go)
% an unlocked door: the runner changes places with it and the door, swung
% aside, pushes it on (see "doors"); a locked one opens to its key (kept)
% or, now and then, a thief's lock-pick set
me(k(C, D, N, Bf), H, F, L, Fa, _) + fixed(door(Kd, unlocked)) => fixed(door(Kd, back(Dr))) + me(k(C, D, N, Bf), H, Dr, L, Fa, Dr) @ R :- dir(Dr), free(N), swap, arrow(Dr, R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + fixed(door(Kd, locked)) => me(k(C, D, N, Bf), H, Dr, L, Fa, Mi) + fixed(door(Kd, unlocked)) @ R :- dir(Dr), opens(C, N, Kd, Q), reset_clock(home), arrow(Dr, Q, R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + fixed(door(Kd, locked)) => me(k(C, D, N, Bf), H, Dr, L, Fa, Mi) + fixed(door(Kd, locked)) @ R :- dir(Dr), opens(C, N, Kd, Q), Q < 1, Q1 is 1 - Q, reset_clock(home), arrow(Dr, Q1, R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + fixed(Kp) => me(k(C, D, N, Bf2), H, Dr, L, Fa, Mi) + fixed(imp(Kp, Dr)) @ R :- dir(Dr), pushable(Kp), pushes(N, Bf, Kp, Bf2, Q), reset_clock(home), arrow(Dr, Q, R).   % (a push takes the beat even when the runner's state stays as it was)
me(k(_, _, _, Bf), _, _, _, _, _) + X => fixed(dead) + X @ R :- dir(Dr), lethal(X, Bf), remove(source), arrow(Dr, R).
% a flame in the way burns (see "hit points"), and a runner with fire
% resistance walking into a fire is burned for a hit point and kept out
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + m(E) => me(k(C, D, N, Bf2), H2, Dr, L, Fa, Mi) + m(E) @ R :- dir(Dr), scorched(N, Bf, H, Bf2, H2), arrow(Dr, R).
me(k(_, _, N, Bf), H, _, _, _, _) + m(E) => fixed(dead) + m(E) @ R :- dir(Dr), scorch_kills(N, Bf, H), remove(source), arrow(Dr, R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + fixed(fire(Kf)) => me(k(C, D, N, Bf), H2, Dr, L, Fa, Mi) + fixed(fire(Kf)) @ R :- dir(Dr), Bf == fireres, H > 1, H2 is H - 1, arrow(Dr, R).
me(k(_, _, _, Bf), H, _, _, _, _) + fixed(fire(Kf)) => fixed(dead) + fixed(fire(Kf)) @ R :- dir(Dr), Bf == fireres, H == 1, remove(source), arrow(Dr, R).
% a runner walking into its guild with credit enough goes up a level
% (see "treasure and guilds")
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + fixed(guild(C, Cr)) => me(k(C, D, N, Bf), H, Dr, L2, Fa, Mi) + fixed(guild(C, Cr2)) @ R :- dir(Dr), levels_up(L, Cr, L2, Cr2), reset_clock(home), arrow(Dr, R).
% blocked: turn to face the obstacle
me(K, H, F, L, Fa, Mi) + pipe(S) => me(K, H, Dr, L, Fa, Mi) + pipe(S) @ R :- dir(Dr), F \== Dr, \+ enters(S, Dr), arrow(Dr, R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + pipe(S) => me(k(C, D, N, Bf), H, Dr, L, Fa, Mi) + pipe(S) @ R :- dir(Dr), F \== Dr, enters(S, Dr), debuff(N), arrow(Dr, R).   % (poisoned or berserk: kept out)
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + pipe(S) => me(k(C, D, N, Bf), H, Dr, L, Fa, Mi) + pipe(S) @ R :- dir(Dr), F \== Dr, enters(S, Dr), calm(N), Bf == burning, arrow(Dr, R).   % (burning: kept out)
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + fixed(door(Kd, S)) => me(k(C, D, N, Bf), H, Dr, L, Fa, Mi) + fixed(door(Kd, S)) @ R :- dir(Dr), F \== Dr, shut_to(C, N, Kd, S), arrow(Dr, R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + fixed(Kp) => me(k(C, D, N, Bf), H, Dr, L, Fa, Mi) + fixed(Kp) @ R :- dir(Dr), F \== Dr, pushable(Kp), \+ can_push(N, Bf, Kp), \+ threads(N, Kp), arrow(Dr, R).
me(K, H, F, L, Fa, Mi) + fixed(Ks) => me(K, H, Dr, L, Fa, Mi) + fixed(Ks) @ R :- dir(Dr), F \== Dr, solid(Ks), arrow(Dr, R).
me(K, H, F, L, Fa, Mi) + fixed(food(Kf)) => me(K, H, Dr, L, Fa, Mi) + fixed(food(Kf)) @ R :- dir(Dr), F \== Dr, arrow(Dr, R).
me(K, H, F, L, Fa, Mi) + fixed(guild(C, Cr)) => me(K, H, Dr, L, Fa, Mi) + fixed(guild(C, Cr)) @ R :- dir(Dr), F \== Dr, arrow(Dr, R).   % (facing it; once facing, walking in levels up when it can)
me(K, H, F, L, Fa, Mi) + X => me(K, H, Dr, L, Fa, Mi) + X @ R :- dir(Dr), F \== Dr, harmless(X), arrow(Dr, R).
% a poisoned, burning or berserk runner cannot enter a pipe; any other
% buff is lost on the way in, and so is any rope
boards(N, N) :- calm(N), \+ rope_held(N).
boards(Hr, none) :- rope_held(Hr).
% strength lets a runner push heavy objects; so does a berserker's rage
solid(wall). solid(rock). solid(dead). solid(bars). solid(wire(_, _)). solid(eye(_, _, _)).
solid(wood). solid(drain). solid(lamp). solid(window).   % (food, below: a 16th clause stopped the compiler unfolding the list)
solid(obj(O)) :- droppable(O).
solid(K) :- plant(K).
solid(K) :- debris(K).
solid(vent(_)).
solid(dw(_, _)).
% pushes(K, Kp, K2, Q): a runner with kit K pushes Kp and has kit K2 after,
% with chance Q: a light object (not its own class's), or a heavy one
% when strong (a push may wear strength off, push_wear/2)
pushes(N, B, Kp, B, 1) :- off_held(N), buffed(B), light(Kp).
pushes(N, B, Kp, B2, Q) :- heavy(Kp), strain(Kp, N, B, B2, Q).
% (the same as tests: a negation must be ground)
can_push(N, B, Kp) :- pushes(N, B, Kp, _, _).
can_open(C, N, Kd) :- opens(C, N, Kd, _).
puts(N) :- dropped(N, _).
% opens(C, N, Kd, Q): a runner of class C with N in its off hand unlocks
% a locked door of kind Kd walking into it, with chance Q: each key opens
% its own kind of door, a thief's lock-pick set any door
opens(C, Ky, Kd, 1) :- class(C), key_of(Ky, Kd).
opens(thief, lockpick, Kd, 0.7) :- door_kind(Kd).
% shut_to(K, Kd, S): a door that stops a runner with kit K: locked, with
% nothing to open it; displaced; any door to a runner holding rope
shut_to(C, N, Kd, locked) :- class(C), off_held(N), door_kind(Kd), \+ can_open(C, N, Kd).
shut_to(C, N, Kd, back(D)) :- class(C), off_held(N), door_kind(Kd), orth(D).
shut_to(C, N, Kd, unlocked) :- class(C), holding(N, _, _), door_kind(Kd).
% levels_up(K, L, C, Cr, L2, Cr2): a runner of class C at level L, at its
% guild of credit Cr, goes up to L2, leaving Cr2
levels_up(L, Cr, L2, Cr2) :- level_cost(L, Cost), credit_cap(M), between(0, M, Cr), Cr >= Cost, L2 is L + 1, Cr2 is Cr - Cost.


% --- the hands: get/drop, throw, use, quaff, fire ----------------------------------

key_code(get, g). key_code(dom, d). key_code(off, o). key_code(throw, t). key_code(use, u).
key_code(quaff, q). key_code(fire, f). key_code(breathe, b).
key_repeat(get, inf, inf). key_repeat(dom, inf, inf). key_repeat(off, inf, inf). key_repeat(throw, inf, inf).
key_repeat(use, inf, inf). key_repeat(quaff, inf, inf). key_repeat(fire, inf, inf).
key_repeat(breathe, 0, 0).   % (active while held: a moving head's step reads the arrows, which releases a latched tap)
key_latch(_, 400).   % a tap waits 0.4 s for the beat that takes it
pressed(K, R) :- beat(B), key(K, G), R = B * G.
% the key's rate times the chance Q of one outcome
pressed(K, Q, R) :- beat(B), key(K, G), BQ is B * Q, R = BQ * G.

% d and o: swap one hand with the cell in front: an object there for that
% hand is taken (as taken/3 says) and the hand's own object put down in
% its place; with bare floor in front the hand's object is put down. A
% debuff in the off hand cannot be put down, so a berserk or poisoned
% runner takes nothing in that hand. g rotates the cell in front through both hands:
% an object in front goes into its hand (as d or o would take it), and
% with bare floor in front the dominant hand's object is put down, or,
% with the dominant hand empty, the off hand's. (Each kind of cell in
% front has its own rule, so that the compiler keys each on the few
% fields it reads.)
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + fixed(obj(O)) => me(k(C, O2, N, Bf), H, F, L, Fa, Mi) + Y @ R :- dir(F), usable_as(C, O, O2), hand_of(O2, dom), put_down(D, Y), dom_keys(R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + floor => me(k(C, none, N, Bf), H, F, L, Fa, Mi) + Y @ R :- dir(F), hand_of(D, dom), dropped(D, Y), dom_keys(R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + fixed(obj(O)) => me(k(C, D, O2, Bf), H, F, L, Fa, Mi) + Y @ R :- dir(F), usable_as(C, O, O2), hand_of(O2, off), put_down(N, Y), off_keys(1, R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + fixed(food(Kf)) => me(k(C, D, food, Bf), H, F, L, Fa, Mi) + Y @ R :- dir(F), food_kind(Kf), put_down(N, Y), off_keys(1, R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + fixed(A) => me(k(C, D, P2, Bf), H, F, L, Fa, Mi) + Y @ R :- dir(F), potion_cell(P, A), carried_potion(P, P2), put_down(N, Y), off_keys(1, R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + floor => me(k(C, D, none, Bf), H, F, L, Fa, Mi) + Y @ R :- dir(F), dropped(N, Y), pressed(off, R).
me(k(C, Kc1, N, Bf), H, F, L, Fa, Mi) + floor => me(k(C, none, none, Bf), H, F, L, Fa, Mi) + Y @ R :- Kc1 == none, dir(F), dropped(N, Y), pressed(get, R).
% carried_potion(P, O): a potion of P picked up is O: healing stays
% healing, any other potion is unidentified
% the keys of the dominant hand (d and g), with the off hand's in "rope"
dom_keys(R) :- beat(B), key(dom, G1), key(get, G2), R = B * G1 + B * G2.

% t: the dominant hand's object flies off from the cell in front
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + X => me(k(C, none, N, Bf), H, F, L, Fa, Mi) + fly(D, F, Nr) @ R :- dir(F), open(X), throwable(D), throw_range(Nr), pressed(throw, R).

% u: use the dominant hand's object on the cell in front. A use works with
% the object's odds/3; a pick-axe that fails is kept, and spends the beat
% (reset_clock/1).
me(k(C, Kc1, N, Bf), H, F, L, Fa, Mi) + X => me(k(C, D2, N, Bf), H, F, L, Fa, Mi) + Y @ R :- Kc1 == pickaxe, dir(F), picked(X, Y, D2), odds(pickaxe, N, Q), pressed(use, Q, R).
me(k(C, Kc1, N, Bf), H, F, L, Fa, Mi) + X => me(k(C, pickaxe, N, Bf), H, F, L, Fa, Mi) + X @ R :- Kc1 == pickaxe, dir(F), picked(X, _, _), odds(pickaxe, N, Q), Q < 1, Q1 is 1 - Q, reset_clock(home), pressed(use, Q1, R).   % (a fumble: nothing changes, but the beat is spent)
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + X => me(k(C, D, N, Bf), H, F, L, Fa, Mi) + Y @ R :- dir(F), blade(D), severs(X, Y), pressed(use, R).
me(k(C, Kc1, N, Bf), H, F, L, Fa, Mi) + X => me(k(C, torch, N, Bf), H, F, L, Fa, Mi) + X @ R :- Kc1 == stick, dir(F), lights(X), pressed(use, R).
me(k(C, Kc1, N, Bf), H, F, L, Fa, Mi) + X => me(k(C, torch, N, Bf), H, F, L, Fa, Mi) + Y @ R :- Kc1 == torch, dir(F), kindled(X, Y), pressed(use, R).
me(k(C, Kc1, N, Bf), H, F, L, Fa, Mi) + X => me(k(C, bucket, N, Bf), H, F, L, Fa, Mi) + Y @ R :- Kc1 == water, dir(F), quenched(X, Y), pressed(use, R).
me(k(C, Kc1, N, Bf), H, F, L, Fa, Mi) + X => me(k(C, water, N, Bf), H, F, L, Fa, Mi) + Y @ R :- Kc1 == bucket, dir(F), filled(X, Y), pressed(use, R).
% what each tool does to the cell in front, as the runner uses it (one
% helper a tool, so that each rule's cases follow the cell in front):
% picked(X, Y, L): a pick-axe turns X into Y and is L after (none: used up)
picked(pipe(S), pipe(S2), pickaxe) :- turned(S, S2).
picked(fixed(wall), floor, none).
picked(fixed(wood), floor, none).
% severs(X, Y): a blade (kept) cuts rope, a tree into a stick, a bush into a herb
severs(rope(K, _, _, _), Y) :- cut_rope(K, Y).
severs(fixed(tree), fixed(obj(stick))).
severs(fixed(bush), fixed(herb)).
% lights(X): a stick held to X becomes a torch
lights(fixed(fire(K))) :- burns(K).
lights(m(D)) :- orth(D).
% kindled(X, Y): a torch (kept) sets X alight, or off
kindled(fixed(wood), fixed(fire(wood))). kindled(fixed(crate), fixed(fire(crate))). kindled(fixed(barrel), fixed(fire(barrel))).
kindled(fixed(herb), fixed(fire(herb))). kindled(fixed(scroll), fixed(fire(scroll))).
kindled(fixed(tree), fixed(fire(tree))). kindled(fixed(bush), fixed(fire(bush))).
kindled(fixed(obj(bomb)), gas(plasma, earth)).
% quenched(X, Y): a full bucket puts out X, leaving Y (and is empty)
quenched(m(D), floor) :- orth(D).
quenched(fixed(fire(K)), Y) :- doused(K, Y).
% filled(X, Y): an empty bucket fills from X, leaving Y
filled(puddle(T), Y) :- under(T, Y).
filled(fixed(drain), fixed(drain)).
% a magic user's full bucket used on a herb brews a potion (see "potions")
me(k(Kc1, Kc2, N, Bf), H, F, L, Fa, Mi) + fixed(herb) => me(k(magic, bucket, N, Bf), H, F, L, Fa, Mi) + fixed(A) @ R :- Kc1 == magic, Kc2 == water, dir(F), brews(P, Q), potion_cell(P, A), pressed(use, Q, R).
% with the dominant hand empty, u uses the off hand: eat the food or drink
% the potion it holds (see "hit points"), or lock or unlock the door in
% front with its key. (Eating ignores the cell in front, so its rule names
% one direction, dir(0), rather than the four.)
me(k(C, Kc1, N, Bf), H, F, L, Fa, Mi) + X => me(k(C, none, N2, Bf2), H2, F, L, Fa, Mi) + X @ R :- Kc1 == none, dir(0), consumed(N, Bf, H, N2, Bf2, H2, Q), pressed(use, Q, R).
me(k(C, Kc1, Ky, Bf), H, F, L, Fa, Mi) + fixed(door(Kd, S)) => me(k(C, none, Ky, Bf), H, F, L, Fa, Mi) + fixed(door(Kd, S2)) @ R :- Kc1 == none, dir(F), key_of(Ky, Kd), toggled(S, S2), reset_clock(home), pressed(use, R).
toggled(locked, unlocked). toggled(unlocked, locked).

% q: drink the potion lying in front, with its own effect (see "potions"),
% without picking it up. A buff it gives takes the buff field; a debuff
% takes the off hand and clears the buff, and what that hand held is put
% down where the potion was. A magic user reads a scroll in front: it is
% used up in a flame heading the way it faces.
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + fixed(A) => me(k(C, D, N2, Bf2), H2, F, L, Fa, Mi) + Y @ R :- dir(F), potion_cell(P, A), quaffed(P, N, Bf, H, N2, Bf2, H2, Q), displaced(N, N2, Y), pressed(quaff, Q, R).
me(k(Kc1, D, N, Bf), H, F, L, Fa, Mi) + fixed(scroll) => me(k(magic, D, N, Bf), H, F, L, Fa, Mi) + m(F) @ R :- Kc1 == magic, dir(F), reset_clock(home), pressed(quaff, R).
% displaced(N, N2, Y): an off hand holding N that comes to hold N2 leaves
% Y where the potion was
displaced(N, N, floor) :- holds(thief, off, N).
displaced(N, N2, Y) :- holds(thief, off, N2), N2 \== N, dropped(N, Y).
displaced(N, N2, floor) :- holds(thief, off, N2), N2 \== N, holds(thief, off, N), \+ puts(N).

% f: fire a bow (a fighter's), a quiver (a ranger's) or a wand (a magic
% user's) held in the dominant hand: a
% projectile (see "projectiles") flies from the cell in front, the way the
% runner faces. A shot uses the bow or quiver up with chance armed/3 gives.
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + X => me(k(C, D, N, Bf), H, F, L, Fa, Mi) + pj(Kp, go, F, 0, G2) @ R :- dir(F), earthy(X, G2), armed(D, Kp, W), Q1 is 1 - W, reset_clock(home), pressed(fire, Q1, R).   % (a shot takes the beat)
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + X => me(k(C, none, N, Bf), H, F, L, Fa, Mi) + pj(Kp, go, F, 0, G2) @ R :- dir(F), earthy(X, G2), armed(D, Kp, W), pressed(fire, W, R).
armed(bow, ray, 0.1). armed(quiver, ray, 0.1). armed(poison_quiver, dart, 0.1). armed(wand, ray, 0.05).
% works(O, F, X, Y, L), for a thrown object and a lone snake's head: O used facing F turns X into Y and becomes L (none:
% used up). A pick-axe turns a straight pipe (and is kept) or breaks a
% wall (and is used up); a blade cuts rope, a tree into a stick and a
% bush into a herb; a full bucket puts out a flame or a fire and is then
% empty, an empty bucket fills from a puddle or a drain; a stick held to a
% flame or a fire becomes a torch; a torch lights a flammable fixture and
% A burning snake segment put out is floor.
works(pickaxe, _, pipe(S), pipe(S2), pickaxe) :- turned(S, S2).
works(pickaxe, _, fixed(wall), floor, none).
works(pickaxe, _, fixed(wood), floor, none).
works(O, _, rope(K, _, _, _), Y, O) :- blade(O), cut_rope(K, Y).   % (cutting rope keeps the blade)
works(O, _, fixed(P), fixed(C), O) :- blade(O), cutting(P, C).   % (a blade cuts a tree into a stick and a bush into a herb)
works(stick, _, fixed(fire(K)), fixed(fire(K)), torch) :- burns(K).
works(stick, _, m(D), m(D), torch) :- orth(D).
works(torch, _, fixed(K), fixed(fire(K)), torch) :- flammable(K).
works(torch, _, fixed(obj(bomb)), gas(plasma, earth), torch).
works(water, _, m(D), floor, bucket) :- orth(D).
works(water, _, fixed(fire(K)), Y, bucket) :- doused(K, Y).
works(bucket, _, puddle(T), Y, water) :- under(T, Y).
works(bucket, _, fixed(drain), fixed(drain), water).
% (works/5 is kept to 16 clauses or fewer, the most the compiler unfolds)
turned(h, v). turned(v, h).
acts_on(O, X) :- works(O, _, X, _, _).
doused(K, fixed(K)) :- flammable(K).
doused(snake, floor).
doused(rope, floor).
blade(pickaxe). blade(sword). blade(dagger).

% --- hit points -----------------------------------------------------------------
%
% A runner has max_hp/1 (8) hit points, at most one buff in its buff
% field (strength, fireres: fire resistance, invis: invisible, so eyes do
% not see it, speed, burning) and at most one debuff in its off hand
% (berserk, poisoned). A debuff replaces whatever the hand held and clears
% the buff. A poisoned, burning or berserk runner cannot enter a pipe;
% entering one takes any other buff away.
%
% The runner acts on its clock, so whatever happens to it over time
% happens on its beats: fate(N, B, H, N2, B2, H2, Q) gives what one beat
% may do, each with its chance. A buff or debuff wears off (wears_off/2:
% strength about one beat in a hundred, fire resistance, berserker and
% invisibility a little less often), burning costs a hit point about one
% beat in six and wears off one in twenty, poison costs one in twelve and
% wears off one in forty; burning and poison may well kill before they
% wear off (a runner both burning and poisoned bleeds at the sum of the
% chances). A step carries the beat's fate; standing still, the same
% chances come at pace/1 beats a second through tick reactions, so a
% burning runner loses about a hit point a second whether it walks or
% waits. Walking into a puddle puts out burning; a potion of healing
% usually cures poison.
%
% Damage, by hazard:
%   - spikes and walking into a fire kill outright (with fire resistance a
%     fire costs a hit point and keeps the runner out);
%   - a flame, walking into the runner or walked into, costs scorch_hp/1
%     (3) hit points and sets the runner burning in place of any buff;
%     with fire resistance it costs one and does not set it alight; a
%     berserker takes one less;
%   - plasma next to the runner costs plasma_hp/1 (2; 1 with fire
%     resistance) at plasma_rate/1 per bond and kills outright at
%     plasma_kill/1 per bond (both: hit points, with a chance of death);
%     fire resistance saves it from the kill; walking into plasma kills;
%   - poison gas next to the runner poisons it (toxic/2), and the particle
%     is used up, leaving the off hand's object where it was; a dart does
%     the same;
%   - an arrow, a snake's bite and a runner's blow cost 2 (see "combat"),
%     a berserker one less.
% Any damage that takes the last hit point kills.
%
% (Hit points are drawn as pips over the runner and its buff is its glow;
% a game meter can only count what its owner's own reactions gain, and
% most damage comes from the other cell's side.)
fate(N, B, H, N, B, H, Q) :- hp(H), off_held(N), buffed(B), fade(N, Q0), fade(B, Q1), bleed(N, Q2), bleed(B, Q3), Q is 1 - Q0 - Q1 - Q2 - Q3.
fate(N, B, H, none, B, H, Q) :- hp(H), debuff(N), buffed(B), wears_off(N, Q).
fate(N, B, H, N, none, H, Q) :- hp(H), off_held(N), buff(B), wears_off(B, Q).
fate(N, B, H, N, B, H2, Q) :- hp(H), H > 1, off_held(N), buffed(B), bleed(N, Q0), bleed(B, Q1), Q is Q0 + Q1, Q > 0, H2 is H - 1.
fade(S, Q) :- ( wears_off(S, Q0) -> Q = Q0 ; Q = 0 ).
bleed(S, Q) :- ( bleeds(S, Q0) -> Q = Q0 ; Q = 0 ).
fatal(N, B, 1, Q) :- off_held(N), buffed(B), bleed(N, Q0), bleed(B, Q1), Q is Q0 + Q1, Q > 0.
wetted(burning, none).
wetted(B, B) :- buffed(B), B \== burning.
% the changes alone, for the ticks of a runner standing still
changes(N, B, H, N2, B2, H2, Q) :- fate(N, B, H, N2, B2, H2, Q), ( N2 \== N ; B2 \== B ; H2 \== H ).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + X => me(k(C, D, N2, Bf2), H2, F, L, Fa, Mi) + X @ R :- dir(0), changes(N, Bf, H, N2, Bf2, H2, Q), pace(P), R is P * Q.
me(k(_, _, N, Bf), H, _, _, _, _) + X => fixed(dead) + X @ R :- dir(0), fatal(N, Bf, H, Q), remove(source), pace(P), R is P * Q.
% hurt(N, H, Dm, H2): Dm hit points of damage, one less for a berserker
% (N in the off hand), leave H2 of H; slain(N, H, Dm): they take the last one
hurt(N, H, Dm, H2) :- hp(H), off_held(N), cut(N, Dm, Dm1), H2 is H - Dm1, H2 >= 1.
slain(N, H, Dm) :- hp(H), off_held(N), cut(N, Dm, Dm1), Dm1 >= H.
cut(berserk, Dm, Dm1) :- Dm1 is max(1, Dm - 1).
cut(N, Dm, Dm) :- off_held(N), N \== berserk.
% a flame: three hit points and burning (in place of any buff), or one
% with fire resistance
scorched(N, fireres, H, fireres, H2) :- hurt(N, H, 1, H2).
scorched(N, B, H, burning, H2) :- buffed(B), B \== fireres, scorch_hp(Dm), hurt(N, H, Dm, H2).
scorch_kills(N, fireres, H) :- slain(N, H, 1).
scorch_kills(N, B, H) :- buffed(B), B \== fireres, scorch_hp(Dm), slain(N, H, Dm).
% plasma: two hit points (one with fire resistance), and a chance of death
% (none with fire resistance)
resisted(fireres, Dm, Dm1) :- Dm1 is max(1, Dm // 2).
resisted(B, Dm, Dm) :- buffed(B), B \== fireres.
gas(plasma, Ggas0) + me(k(C, D, N, Bf), H, F, L, Fa, Mi) => gas(plasma, Ggas0) + me(k(C, D, N, Bf), H2, F, L, Fa, Mi) @ R :- dir(Dn), orth(Dn), plasma_hp(Dm0), resisted(Bf, Dm0, Dm), hurt(N, H, Dm, H2), plasma_rate(R).
gas(plasma, Ggas0) + me(k(_, _, N, Bf), H, _, _, _, _) => gas(plasma, Ggas0) + fixed(dead) @ R :- dir(Dn), orth(Dn), plasma_hp(Dm0), resisted(Bf, Dm0, Dm), slain(N, H, Dm), remove(target), plasma_rate(R).
gas(plasma, Ggas0) + me(k(_, _, _, Bf), _, _, _, _, _) => gas(plasma, Ggas0) + fixed(dead) @ R :- dir(Dn), orth(Dn), buffed(Bf), Bf \== fireres, remove(target), plasma_kill(R).
% poison gas: the particle is used up, the buff is cleared, and what the
% off hand held is put down in its place
gas(Kg, G) + me(k(C, D, N, _), H, F, L, Fa, Mi) => Y + me(k(C, D, poisoned, none), H, F, L, Fa, Mi) @ R :- dir(Dn), orth(Dn), toxic(Kg, R), off_held(N), N \== poisoned, left_by(N, G, Y).
% left_by(N, G, Y): a particle on terrain G used up as it takes the off
% hand's N leaves Y: N put down, or the terrain
left_by(N, _, Y) :- dropped(N, Y).
left_by(N, G, Y) :- holds(thief, off, N), \+ puts(N), under(G, Y).
% consumed(N, B, H, N2, B2, H2, Q): eating or drinking N from the off hand
% with buff B takes hit points H to H2 and leaves N2 and B2, with chance Q.
% Food is a good meal (+1, half the time), an excellent one (+2, a
% quarter) or spoiled (nothing). A potion of healing restores every hit
% point; an unidentified potion is strength, fire resistance,
% invisibility, speed or poison, a fifth each (see "potions").
consumed(food, B, H, none, B, H2, Q) :- meal(N, Q), buffed(B), hp(H), max_hp(M), H2 is min(M, H + N).
consumed(health, B, H, none, B, M, 1) :- buffed(B), hp(H), max_hp(M).
consumed(unknown, B, H, N2, B2, H, Q) :- effect(unknown, E, Q), affected(E, none, B, N2, B2), hp(H).
meal(1, 0.5). meal(2, 0.25). meal(0, 0.25).

% --- potions ---------------------------------------------------------------------
%
% Potions lie in the level as pushables (potion_cell/2: strength_potion
% and the like), and are drunk in place
% with q (above). quaffed(P, N, B, H, N2, B2, H2, Q): drinking P with N
% in the off hand, buff B and H hit points leaves N2, B2 and H2, with
% chance Q. Strength is berserker rage half the time; fire resistance is
% rage a third of the time; invisibility and speed are what they say;
% healing restores every hit point and cures poison two times in three
% (and leaves any other status); an unidentified potion is any of the
% potions that give a buff, or poison, a fifth each. A buff replaces the
% buff, but not while a debuff is held (the potion is drunk for nothing);
% a debuff takes the off hand and clears the buff (affected/5).
quaffed(P, N, B, H, N2, B2, H, Q) :- effect(P, E, Q), affected(E, N, B, N2, B2), hp(H).
quaffed(health, poisoned, B, _, none, B, M, Q) :- buffed(B), max_hp(M), Q is 2 / 3.
quaffed(health, poisoned, B, _, poisoned, B, M, Q) :- buffed(B), max_hp(M), Q is 1 / 3.
quaffed(health, N, B, _, N, B, M, 1) :- holds(thief, off, N), N \== poisoned, buffed(B), max_hp(M).
effect(strength, strength, 0.5). effect(strength, berserk, 0.5).
effect(fireres, fireres, Q) :- Q is 2 / 3.
effect(fireres, berserk, Q) :- Q is 1 / 3.
effect(invis, invis, 1). effect(speed, speed, 1).
effect(unknown, E, 0.2) :- member(E, [strength, fireres, invis, speed, poisoned]).
% affected(E, N, B, N2, B2): status E taken with N in the off hand and buff
% B leaves N2 and B2
affected(E, N, B, N, E) :- buff(E), calm(N), buffed(B).
affected(E, N, B, N, B) :- buff(E), debuff(N), buffed(B).
affected(E, N, B, E, none) :- debuff(E), holds(thief, off, N), buffed(B).
% (holds(thief, off, N) lists every off-hand value: the thief's list holds
% the lock-pick set as well as everything common to the classes)
% brews(P, Q): a magic user's full bucket on a herb brews potion P with
% chance Q
brews(health, 0.5). brews(strength, 0.25). brews(fireres, 0.25).

% --- combat ---------------------------------------------------------------------
%
% A fight is a pair reaction between an attacker and a defender. Each side's
% bonuses are summed (attack/6 and defense/5 below), and an attack hits with
% chance 1 / (1 + exp(-(A - D))), a logistic in the difference of the
% attacker's attack bonus A and the defender's defense bonus D, worked out
% at compile time for each pair of states. The fights between runners read
% both kits, levels, factions and poses, so they are lowered to code
% (compile_option(lower(auto)) below).
%
% Bonuses: class (fighter +2, ranger +1, thief 0, magic user -1) and level
% (0 at level 1, +1 a level above it) count for attack and defense. The
% weapon in the dominant hand adds to attack (pick-axe +2, sword +3, stick
% +1, dagger +1, bare hands 0), and a shield in the off hand adds 1 to
% defense. Statuses, as attack and defense: strength +1 and +1, fire
% resistance -1 and +2, berserker +2 and -1, invisibility +3 and +2, speed
% +2 and +3, poisoned -2 and -1, burning -1 and -2. Terrain counts in
% footing/3 (mud -1 attack and defense, paved +1 defense), but a runner
% does not know the ground under it, so its fights count earth.
%
% Attacks go the way the attacker faces. The victim's defense drops by 1
% when it faces a quarter turn away from its attacker and by 2 with its
% back turned (facing_penalty/3). A blow that lands costs blow_hp/1 (2)
% hit points (a berserker takes one less). On a victim with no status it
% brings on berserker rage, with chance 0.8 from an attacker of the
% victim's own faction and 0.2 from one of the other faction
% (berserk_chance/2), and, independently, it turns the victim to face its
% attacker with chance 0.8 (face_chance/1). An uncontrolled runner attacks
% a runner of the other faction that it faces now and then
% (spont_attack/1), and any runner when it is berserk, more often
% (berserk_attack/1); the player attacks with u (keyed_fight/0, see
% spec/pipeline-queue.md).
%
% The fights: a runner cutting a snake segment with a weapon (a snake's
% defense is 0), a lone head cutting with the weapon in its mouth, a
% snake biting a runner (a snake's attack is 0), and a runner striking a
% runner. A weapon used against a snake may break: a stick easily, a
% pick-axe now and then, a sword or a dagger rarely (breaks/2).
class_bonus(fighter, 2). class_bonus(ranger, 1). class_bonus(thief, 0). class_bonus(magic, -1).
weapon(pickaxe, 2). weapon(sword, 3). weapon(stick, 1). weapon(dagger, 1).
breaks(stick, 0.25). breaks(pickaxe, 0.05). breaks(sword, 0.01). breaks(dagger, 0.02).
status_bonus(none, 0, 0).                   % status_bonus(S, Attack, Defense)
status_bonus(strength, 1, 1).
status_bonus(fireres, -1, 2).
status_bonus(berserk, 2, -1).
status_bonus(invis, 3, 2).
status_bonus(speed, 2, 3).
status_bonus(poisoned, -2, -1).
status_bonus(burning, -1, -2).
wields(O, N) :- ( weapon(O, N0) -> N = N0 ; N = 0 ).
% held_bonus(N, A, D): the off hand's part of the sums (a debuff, or a shield)
held_bonus(N, A, D) :- ( status_bonus(N, A0, D0) -> A = A0, D = D0 ; N == shield -> A = 0, D = 1 ; A = 0, D = 0 ).
level_bonus(L, B) :- level(L), B is L - 1.
attack(C, D, N, B, L, A) :- class_bonus(C, CB), wields(D, W), held_bonus(N, HA, _), status_bonus(B, BA, _), level_bonus(L, LB), A is CB + W + HA + BA + LB.
defense(C, N, B, L, Df) :- class_bonus(C, CB), held_bonus(N, _, HD), status_bonus(B, _, BD), level_bonus(L, LB), Df is CB + HD + BD + LB.
% footing(G, Attack, Defense): mud -1 and -1, paved ground +1 defense
footing(earth, 0, 0). footing(grass, 0, 0). footing(mud, -1, -1). footing(paved, 0, 1).
hit_chance(A, D, P) :- P is 1 / (1 + exp(-(A - D))).
snake_attack(0). snake_defense(0).
% facing_penalty(A, F, P): a victim facing F attacked from its side
% toward A (the attacker faces A) loses P from its defense: 0 facing the
% attacker, 1 a quarter turn off, 2 with its back turned
facing_penalty(A, F, 0) :- orth(A), back(A, F).
facing_penalty(A, F, 1) :- orth(A), orth(F), F \== A, \+ back(A, F).
facing_penalty(A, A, 2) :- orth(A).
spont_attack(0.3).                          % an uncontrolled runner attacking the other faction, a second
berserk_attack(1.0).                        % a berserk uncontrolled runner attacking anyone, a second
berserk_chance(same, 0.8).                  % a blow bringing on rage in a victim with no status: from its own faction,
berserk_chance(other, 0.2).                 % and from the other faction
face_chance(0.8).                           % a blow turning its victim to face the attacker
blow_hp(2).                                 % what a blow costs
keyed_fight.                                % (the player's u against a runner: on since the compiler round of main 505b5b8)
% rage_weights(N, B, N2, W1, W0): a blow landing on a victim with N in the
% off hand and buff B leaves N2 there; W1 and W0 weigh the chance of rage
% (see struck_rates/7): 1 and 0 for rage, 0 and 1 for none, 0 and 0 for a
% victim with a status. Rage destroys what the off hand held.
rage_weights(N, none, berserk, 1, 0) :- calm(N).
rage_weights(N, none, N, 0, 1) :- calm(N).
rage_weights(N, B, N, 0, 0) :- debuff(N), buffed(B).
rage_weights(N, B, N, 0, 0) :- calm(N), buff(B).
% turned(A, F, F2, Q): a victim facing F struck from its side toward A
% faces F2 after, with chance Q: it turns to face the attacker with
% chance face_chance/1
turned(A, F, F2, Q) :- orth(A), orth(F), back(A, F2), F2 \== F, face_chance(Q).
turned(A, F, F, Q) :- orth(A), orth(F), back(A, F2), F2 \== F, face_chance(Q0), Q is 1 - Q0.
turned(A, F, F, 1) :- back(A, F).
% struck_rates(N, Fa, Fa2, W1, W0, Rh, Qr): an uncontrolled attacker with
% N in its off hand, of faction Fa, attacks a victim of faction Fa2 at Rh a
% second (the other faction at spont_attack/1, anyone at berserk_attack/1
% when it is berserk), and the victim's rage, weighed by W1 and W0, has
% chance Qr (berserk_chance/2: by whether the factions differ). Written as
% arithmetic on two lookups, the attacker's rage (0 or 1) and the
% difference of the factions.
struck_rates(N, Fa, Fa2, W1, W0, Rh, Qr) :- rage_of(N, Bz), Bv is Bz, Df is Fa - Fa2, spont_attack(S), berserk_attack(Bk),
    berserk_chance(same, Ps), berserk_chance(other, Po),
    Rh is Bk * Bv + S * Df * Df * (1 - Bv), Pr is Po + (Ps - Po) * (1 - Df * Df), Qr is W1 * Pr + W0 * (1 - Pr) + (1 - W1 - W0).
rage_of(berserk, 1).
rage_of(N, 0) :- off_held(N), N \== berserk.
% an uncontrolled runner strikes the runner it faces (idle/1: no cursor)
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + me(k(C2, D2, N2, Bf2), H2, F2, L2, Fa2, Mi2) => me(k(C, D, N, Bf), H, F, L, Fa, Mi) + me(k(C2, D2, N3, Bf2), H3, F3, L2, Fa2, Mi2) @ R :- dir(F), attack(C, D, N, Bf, L, A), defense(C2, N2, Bf2, L2, D0), facing_penalty(F, F2, Pen), Df is D0 - Pen, hit_chance(A, Df, P), blow_hp(Dm), hurt(N2, H2, Dm, H3), rage_weights(N2, Bf2, N3, W1, W0), turned(F, F2, F3, Qt), struck_rates(N, Fa, Fa2, W1, W0, Rh, Qr), idle(G), RQ is Rh * P * Qr * Qt, R = RQ * G.
% a blow that takes the last hit point kills
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + me(k(C2, _, N2, Bf2), H2, F2, L2, Fa2, Mi2) => me(k(C, D, N, Bf), H, F, L, Fa, Mi) + fixed(dead) @ R :- dir(F), attack(C, D, N, Bf, L, A), defense(C2, N2, Bf2, L2, D0), facing_penalty(F, F2, Pen), Df is D0 - Pen, hit_chance(A, Df, P), blow_hp(Dm), slain(N2, H2, Dm), struck_rates(N, Fa, Fa2, 0, 0, Rh, _), remove(target), idle(G), RQ is Rh * P, R = RQ * G.
% the player's blow with u (keyed_fight/0)
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + me(k(C2, D2, N2, Bf2), H2, F2, L2, Fa2, Mi2) => me(k(C, D, N, Bf), H, F, L, Fa, Mi) + me(k(C2, D2, N3, Bf2), H3, F3, L2, Fa2, Mi2) @ R :- keyed_fight, dir(F), attack(C, D, N, Bf, L, A), defense(C2, N2, Bf2, L2, D0), facing_penalty(F, F2, Pen), Df is D0 - Pen, hit_chance(A, Df, P), blow_hp(Dm), hurt(N2, H2, Dm, H3), rage_weights(N2, Bf2, N3, W1, W0), turned(F, F2, F3, Qt), struck_rates(N, Fa, Fa2, W1, W0, _, Qr), PQ is P * Qr * Qt, reset_clock(home), pressed(use, PQ, R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + me(k(C2, _, N2, Bf2), H2, F2, L2, _, Mi2) => me(k(C, D, N, Bf), H, F, L, Fa, Mi) + fixed(dead) @ R :- keyed_fight, dir(F), attack(C, D, N, Bf, L, A), defense(C2, N2, Bf2, L2, D0), facing_penalty(F, F2, Pen), Df is D0 - Pen, hit_chance(A, Df, P), blow_hp(Dm), slain(N2, H2, Dm), remove(target), reset_clock(home), pressed(use, P, R).

% --- pushing --------------------------------------------------------------------

% A pushed object carries the impulse imp(K, D) and moves if the cell
% beyond is floor (or a puddle, which it splashes away). A pushable object
% ahead takes the impulse on with chance passes/3, and with the rest of the
% chance it fizzles, unless the two craft (see "pushables and crafting").
% Anything else stops it.
fixed(imp(K, D)) + X => floor + fixed(K) @ R :- dir(D), slides(X), fast(R).
fixed(imp(K, D)) + fixed(J) => fixed(K) + fixed(imp(J, D)) @ R :- dir(D), passes(K, J, Q), fast(F), R is F * Q.
fixed(imp(K, D)) + fixed(J) => fixed(K) + fixed(J) @ R :- dir(D), passes(K, J, Q), fast(F), R is F * (1 - Q).
fixed(imp(K, D)) + fixed(J) => fixed(K) + fixed(J) @ R :- dir(D), pushable(K), immovable(J), \+ crafts(K, J), fast(R).
fixed(imp(K, D)) + X => fixed(K) + X @ R :- dir(D), pushable(K), halts(X), fast(R).
% the share of velocity an elastic collision passes from mass M1 to M2,
% at most all of it, less the friction
passes(K, J, Q) :- mass(K, M1), mass(J, M2), \+ crafts(K, J), friction(Mu), Q is min(1, 2 * M1 / (M1 + M2)) * (1 - Mu).
immovable(wall). immovable(rock). immovable(gem). immovable(spikes). immovable(dead).
immovable(bars). immovable(wood). immovable(drain). immovable(fire(_)). immovable(lamp). immovable(window).
immovable(obj(O)) :- droppable(O).
immovable(food(_)). immovable(guild(_, _)).
immovable(K) :- plant(K).
immovable(door(_, _)). immovable(wire(_, _)). immovable(eye(_, _, _)).
immovable(K) :- debris(K).
immovable(vent(_)).
immovable(dw(_, _)).
immovable(imp(_, _)).
halts(pipe(_)). halts(ground(_)). halts(m(_)). halts(fly(_, _, _)). halts(rope(_, _, _, _)).
halts(me(k(_, _, N, _), _, _, _, _, M)) :- off_held(N), runner_imp(M), ( holding(N, _, _) ; M \== none ).   % (a runner holding no rope, not already shoved, takes the impulse: see "pushable runners")
halts(pp(_, _, _, _, _, _)).
halts(hd(_, _, _, _, _, _)). halts(lh(_, _, _, _, _)). halts(sn(_, _, _, _, _, _, _)). halts(ph(_, _, _, _, _)).
halts(pj(_, _, _, _, _)).
% strain(Kp, N, B, B2, Q): a strong runner (strength, or berserker rage in
% its off hand N) with buff B pushing Kp has buff B2 after, with chance Q
strain(Kp, N, strength, strength, Q) :- calm(N), push_wear(Kp, W), Q is 1 - W.
strain(Kp, N, strength, none, W) :- calm(N), push_wear(Kp, W).
strain(Kp, berserk, B, B, 1) :- buffed(B), push_wear(Kp, _).          % (a berserker's rage does not wear off by pushing)
stays(fixed(_)). stays(pipe(_)). stays(m(_)). stays(fly(_, _, _)). stays(puddle(_)). stays(ground(_)). stays(gas(plasma, _)).   % occupied, but no impulse
stays(me(_, _, _, _, _, _)). stays(pp(_, _, _, _, _, _)).
stays(hd(_, _, _, _, _, _)). stays(lh(_, _, _, _, _)). stays(sn(_, _, _, _, _, _, _)). stays(ph(_, _, _, _, _)).
stays(pj(_, _, _, _, _)).

% --- pushables and crafting ------------------------------------------------------
%
% A crafting reaction is a pair reaction in which a pushable A reacts with
% B only while A carries an impulse onto B's cell. A potion pushed onto a
% potion mixes with it (mixed/3); treasure pushed into a guild adds its
% value to the guild's credit (see "treasure and guilds").
crafts(A, B) :- potion_cell(_, A), potion_cell(_, B).
crafts(T, guild(C, Cr)) :- treasure(T, _), fixture(guild(C, Cr)).
fixed(imp(Pa, D)) + fixed(Pb) => floor + fixed(Pm) @ R :- dir(D), potion_cell(A, Pa), potion_cell(B, Pb), mixed(A, B, M), potion_cell(M, Pm), fast(R).
fixed(imp(T, D)) + fixed(guild(C, Cr)) => floor + fixed(guild(C, Cr2)) @ R :- dir(D), treasure(T, V), credit_cap(M), between(0, M, Cr), Cr2 is min(M, Cr + V), fast(R).
% mixed(A, B, M): healing and strength make speed, strength and fire
% resistance make invisibility; anything else is unidentified
mixed(A, B, M) :- mix(A, B, M).
mixed(A, B, M) :- mix(B, A, M).
mixed(A, B, unknown) :- potion_kind(A), potion_kind(B), \+ mixes(A, B).
mixes(A, B) :- mix(A, B, _).
mixes(A, B) :- mix(B, A, _).
mix(health, strength, speed). mix(strength, fireres, invis).

% --- treasure and guilds ---------------------------------------------------------
%
% Treasure is pushable: coins (worth 1) and jewels (worth 4). A guild is a
% fixture per class, guild(Class, Credit). Treasure pushed into it (a
% crafting reaction, above) is used up and adds its value to the credit,
% up to credit_cap/1, so the runner need not be next to the guild when the
% treasure arrives. A runner of that class walking into its guild with
% credit enough for its next level (level_cost/2: 2, 4 and 6) goes up a
% level, and the cost comes off the credit (see "walking").

% --- doors ---------------------------------------------------------------------
%
% A door, door(Kind, State), is copper, brass or iron, locked or unlocked.
% Doors are not pipes. Its key, a skeleton key kept when used, unlocks it:
% the key of its kind, carried in the off hand, as the runner walks into
% the door (u with the dominant hand empty locks or unlocks the door in
% front). A thief's lock-pick
% set opens any locked door 7 times in 10. A runner walking into an
% unlocked door changes places with it, and the door, displaced,
% remembers the way back to its frame, door(Kind, back(D)); the door
% pushes the runner on (an impulse toward D, see "pushable runners"), and
% as soon as the frame is bare floor the door swings back into it. If the
% way ahead is blocked the impulse is spent, the runner stands in the
% doorway, and the door waits. Snakes smash through unlocked doors (the
% door is gone) and stop at locked ones. Nothing is pushed through a door.
fixed(door(K, back(D))) + floor => floor + fixed(door(K, unlocked)) @ R :- dir(D), fast(R).

% --- thrown objects -------------------------------------------------------------

% fly on over floor while the range lasts; land at the end of the range or
% before an obstacle; an object that lands before something it acts on is
% used on it, with its odds: it works and is gone or lies there as what it
% became, or it fails and lies there unchanged
fly(O, D, N) + X => floor + fly(O, D, N1) @ R :- dir(D), open(X), N > 1, N1 is N - 1, fast(R).
fly(O, D, 1) + X => Z + X @ R :- dir(D), open(X), dropped(O, Z), fast(R).
fly(O, D, _) + X => Z + Y @ R :- dir(D), still(X), works(O, D, X, Y, L), put_down(L, Z), odds(O, Q), fast(F), R is F * Q.
fly(O, D, _) + X => Z + X @ R :- dir(D), still(X), acts_on(O, X), failed(O, L), dropped(L, Z), odds(O, Q), fast(F), R is F * (1 - Q).
fly(O, D, _) + X => Z + X @ R :- dir(D), still(X), \+ acts_on(O, X), dropped(O, Z), fast(R).
fly(O, D, _) + X => Z + X @ R :- dir(D), harmless(X), dropped(O, Z), fast(R).
fly(O, D, _) + ground(T) => Z + ground(T) @ R :- dir(D), dropped(O, Z), fast(R).   % (it lands before ground other than earth)
still(fixed(_)). still(pipe(_)). still(m(_)). still(puddle(_)). still(gas(plasma, _)).   % what an object can act on, and the rest of its kinds

% --- pipes ----------------------------------------------------------------------

straight(h). straight(v).

% Two kinds of rider share the pipes: the runner, pp(S, Kit, HP, Level,
% Faction, D), and a lone snake's head, ph(S, T, Len, O, D), carrying its
% stored length and its object. Their rules are the same, written once for
% each.
% out(L, D, X, C): carrying L, a rider heading D leaves the pipe into X
% (floor, a puddle or a gem) as C: the runner on foot with no buff, or a
% lone head
out(runner(K, H, L, Fa), D, X, me(K, H, D, L, Fa, none)) :- landing(X), stepped_on(X, earth).
out(snake(Z, O), D, X, lh(D, go, Z, O, earth)) :- landing(X), stepped_on(X, earth).
landing(floor).
landing(ground(_)).
landing(puddle(_)).
landing(gas(K, _)) :- thin(K).
landing(fixed(gem)) :- gain(gems, 1).

% a straight segment: on into any segment, out onto floor, a puddle or a
% gem, killed by spikes, a flame or a fire, else bounce
pp(S, K, H, L, Fa, D) + pipe(Q) => pipe(S) + pp(Q, K, H, L, Fa, D) @ R :- dir(D), straight(S), rides(Q, D), swap, pipe_beat(R).
pp(S, K, H, L, Fa, D) + pipe(Q) => pp(S, K, H, L, Fa, B) + pipe(Q) @ R :- dir(D), straight(S), straight(Q), \+ aligned(Q, D), back(D, B), pipe_beat(R).   % (a straight segment across the way bounces the runner: its rider heads along its axis)
pp(S, K, H, L, Fa, D) + X => pipe(S) + C @ R :- dir(D), straight(S), out(runner(K, H, L, Fa), D, X, C), swap, pipe_beat(R).
pp(S, _, _, _, _, D) + X => fixed(dead) + X @ R :- dir(D), straight(S), lethal(X, none), remove(source), pipe_beat(R).
pp(S, K, H, L, Fa, D) + fixed(Kf) => pp(S, K, H, L, Fa, B) + fixed(Kf) @ R :- dir(D), straight(S), rebounds(Kf), back(D, B), pipe_beat(R).
pp(S, K, H, L, Fa, D) + X => pp(S, K, H, L, Fa, B) + X @ R :- dir(D), straight(S), harmless(X), back(D, B), pipe_beat(R).
pp(S, K, H, L, Fa, D) + X => pp(S, K, H, L, Fa, B) + X @ R :- dir(D), straight(S), unearthed(X), back(D, B), pipe_beat(R).   % (a rider comes out only onto earth)
ph(S, entered, Z, O, D) + pipe(Q) => pipe(S) + ph(Q, entered, Z, O, D) @ R :- dir(D), straight(S), segment(Q), swap, pipe_beat(R).
ph(S, entered, Z, O, D) + X => pipe(S) + C @ R :- dir(D), straight(S), out(snake(Z, O), D, X, C), swap, pipe_beat(R).
ph(S, entered, _, _, D) + X => fixed(dead) + X @ R :- dir(D), straight(S), lethal(X, none), remove(source), pipe_beat(R).
ph(S, entered, Z, O, D) + fixed(K) => ph(S, entered, Z, O, B) + fixed(K) @ R :- dir(D), straight(S), rebounds(K), back(D, B), pipe_beat(R).
ph(S, entered, Z, O, D) + X => ph(S, entered, Z, O, B) + X @ R :- dir(D), straight(S), harmless(X), back(D, B), pipe_beat(R).
ph(S, entered, Z, O, D) + X => ph(S, entered, Z, O, B) + X @ R :- dir(D), straight(S), unearthed(X), back(D, B), pipe_beat(R).   % (a lone head comes out only onto earth)
unearthed(ground(_)). unearthed(puddle(T)) :- terrain(T), T \== earth.
rebounds(K) :- solid(K).
rebounds(K) :- pushable(K).
rebounds(door(_, _)). rebounds(guild(_, _)). rebounds(food(_)).

% a junction: left, then right, then ahead, then back; a turn enters only
% the straight segment aligned with it
pp(j, K, H, L, Fa, D) + pipe(Q) => pipe(j) + pp(Q, K, H, L, Fa, Lt) @ R :- dir(Lt), left(D, Lt), aligned(Q, Lt), swap, pipe_beat(R).
pp(j, K, H, L, Fa, D) + X => pp(jl, K, H, L, Fa, D) + X @ R :- dir(Lt), left(D, Lt), closed(X, Lt), pipe_beat(R).
pp(jl, K, H, L, Fa, D) + pipe(Q) => pipe(j) + pp(Q, K, H, L, Fa, Rt) @ R :- dir(Rt), right(D, Rt), aligned(Q, Rt), swap, pipe_beat(R).
pp(jl, K, H, L, Fa, D) + X => pp(jb, K, H, L, Fa, D) + X @ R :- dir(Rt), right(D, Rt), closed(X, Rt), pipe_beat(R).
pp(jb, K, H, L, Fa, D) + pipe(Q) => pipe(j) + pp(Q, K, H, L, Fa, D) @ R :- dir(D), aligned(Q, D), swap, pipe_beat(R).
pp(jb, K, H, L, Fa, D) + X => pp(jb, K, H, L, Fa, B) + X @ R :- dir(D), closed(X, D), back(D, B), pipe_beat(R).
ph(j, entered, Z, O, D) + pipe(Q) => pipe(j) + ph(Q, entered, Z, O, L) @ R :- dir(L), left(D, L), aligned(Q, L), swap, pipe_beat(R).
ph(j, entered, Z, O, D) + X => ph(j, left_tried, Z, O, D) + X @ R :- dir(L), left(D, L), closed(X, L), pipe_beat(R).
ph(j, left_tried, Z, O, D) + pipe(Q) => pipe(j) + ph(Q, entered, Z, O, Rt) @ R :- dir(Rt), right(D, Rt), aligned(Q, Rt), swap, pipe_beat(R).
ph(j, left_tried, Z, O, D) + X => ph(j, both_tried, Z, O, D) + X @ R :- dir(Rt), right(D, Rt), closed(X, Rt), pipe_beat(R).
ph(j, both_tried, Z, O, D) + pipe(Q) => pipe(j) + ph(Q, entered, Z, O, D) @ R :- dir(D), aligned(Q, D), swap, pipe_beat(R).
ph(j, both_tried, Z, O, D) + X => ph(j, both_tried, Z, O, B) + X @ R :- dir(D), closed(X, D), back(D, B), pipe_beat(R).
% closed(X, D): a junction cannot leave toward D into X
closed(floor, _). closed(puddle(_), _). closed(ground(_), _). closed(fixed(_), _). closed(gas(_, _), _).
closed(pipe(Q), D) :- orth(D), segment(Q), \+ aligned(Q, D).
closed(m(_), _). closed(fly(_, _, _), _).
closed(me(_, _, _, _, _, _), _). closed(pp(_, _, _, _, _, _), _).
closed(hd(_, _, _, _, _, _), _). closed(lh(_, _, _, _, _), _). closed(sn(_, _, _, _, _, _, _), _). closed(ph(_, _, _, _, _), _).
closed(pj(_, _, _, _, _), _). closed(bag(_, _, _, _, _, _, _), _).

% --- flames ---------------------------------------------------------------------

% a flame walks on over floor, goes out in a puddle (soaking it up), kills a
% snake's head it walks into, and turns left at anything else
m(D) + floor => floor + m(D) @ R :- dir(D), flame_beat(R).
m(D) + puddle(T) => gas(steam, earth) + Y @ R :- dir(D), under(T, Y), flame_beat(R).      % (a puff of steam where it was)
m(D) + gas(K, _) => floor + m(D) @ R :- dir(D), inert(K), flame_beat(R).
m(D) + X => m(D) + fixed(dead) @ R :- dir(D), prey(X), remove(target), flame_beat(R).
% a flame that walks into a runner burns it (see "hit points") and turns left
m(Dm) + me(k(C, D, N, Bf), H, F, L, Fa, Mi) => m(Lt) + me(k(C, D, N, Bf2), H2, F, L, Fa, Mi) @ R :- dir(Dm), left(Dm, Lt), scorched(N, Bf, H, Bf2, H2), flame_beat(R).
m(Dm) + me(k(_, _, N, Bf), H, _, _, _, _) => m(Dm) + fixed(dead) @ R :- dir(Dm), scorch_kills(N, Bf, H), remove(target), flame_beat(R).
m(D) + X => m(L) + X @ R :- dir(D), blocks_flame(X), left(D, L), flame_beat(R).
prey(hd(_, _, _, _, _, _)). prey(lh(_, _, _, _, _)).
blocks_flame(fixed(_)). blocks_flame(pipe(_)). blocks_flame(m(_)). blocks_flame(fly(_, _, _)). blocks_flame(pp(_, _, _, _, _, _)).
blocks_flame(sn(_, _, _, _, _, _, _)). blocks_flame(ph(_, _, _, _, _)). blocks_flame(pj(_, _, _, _, _)).
blocks_flame(gas(K, _)) :- flammable_gas(K).   % (the fumes catch, from their side)
blocks_flame(gas(plasma, _)).
blocks_flame(ground(_)).   % (flames keep to bare earth, which leaves the terrain as it is)
blocks_flame(rope(_, _, _, _)). blocks_flame(bag(_, _, _, _, _, _, _)).
% --- the snake --------------------------------------------------------------------

% The snake is a polymer, a chain of segments sn(In, Out, L, W, Pu, N) ending in a
% head hd(In, Mode, S, O, Wh), joined by the bonds of the pair b. The head
% steps into the cell ahead and the cell it leaves becomes a segment, its in
% port the head's and its out port the step's direction; the head's in port
% points back at it. The tail, the segment whose in port is null, contracts
% a cell a beat: it empties its cell and the next segment's in port goes
% null, so that segment is the tail, or the head is lone, lh(Face, Mode, S,
% O), with no port at all. Head extending and tail contracting are the
% slithering-snake move; segments never move on their own.
%
% A step with stored length S > 0 lays a segment with L = 1 and takes a
% unit from S. A tail with L = 1 spends its beat dropping to L = 0, so each
% such segment holds the tail back a beat and the snake grows a cell. In
% the doubling range S halves with chance 2/S a step instead, so the units
% laid average S.

% enter(X, O, O2, W, A, Soak): a head holding O steps into X and holds O2,
% the segment it lays wet or dry, eats A units, and is soaked to Soak:
% floor, a gas (scattered), a puddle (which wets the segment laid as the
% head steps in), a gem (scored), an object, food or an unlocked door
% (smashed). An object the snake can carry is picked up by an empty mouth;
% food is swallowed (swallowed/3); any other object is destroyed.
enter(floor, O, O, dry, 0, dry).
enter(gas(K, _), O, O, dry, 0, dry) :- thin(K).
enter(puddle(earth), O, O, wet, 0, dry).
enter(fixed(gem), O, O, dry, 0, dry) :- gain(gems, 1).
enter(fixed(food(P)), O, O, dry, A, Soak) :- mouth(O), swallowed(P, A, Soak).
enter(fixed(obj(P)), none, P, dry, 0, dry) :- mouth(P), P \== none.
enter(fixed(obj(P)), O, O, dry, 0, dry) :- crushed(P, O).
% crushed(P, O): a head holding O destroys P: what it can neither carry
% nor swallow, and an object it could carry when its mouth is full
crushed(P, O) :- droppable(P), \+ mouth(P), \+ class_object(P), mouth(O).
crushed(P, O) :- mouth(P), P \== none, mouth(O), O \== none.
enter(fixed(door(K, S)), O, O, dry, 0, dry) :- door_kind(K), smashed(S), mouth(O).
% a snake smashes through an unlocked door, in its frame or swung aside
smashed(unlocked).
smashed(back(D)) :- orth(D).
enter(rope(K, _, _, loose), O, O, dry, 0, dry) :- frail(K).
% walk_in/6: the same without objects, for a head with a body, which deals
% with an object ahead in place before it steps (gulp/5 below)
walk_in(floor, O, O, dry, 0, dry).
walk_in(gas(K, _), O, O, dry, 0, dry) :- thin(K).
walk_in(puddle(earth), O, O, wet, 0, dry).
walk_in(fixed(gem), O, O, dry, 0, dry) :- gain(gems, 1).
walk_in(fixed(door(K, S)), O, O, dry, 0, dry) :- door_kind(K), smashed(S), mouth(O).
walk_in(rope(K, _, _, loose), O, O, dry, 0, dry) :- frail(K).   % (it breaks through loose rope)
% gulp(P, O, O2, A, Soak): a head holding O meets object P ahead and holds
% O2, eats A units and is soaked to Soak; the object is gone, and the head
% steps into its cell on its next beat (one beat for the swallowing; doing
% it within the step made the step's tables several times as large, and
% the browser's compiler ran out of memory)
gulp(P, none, P, 0, dry) :- mouth(P), P \== none.
gulp(P, O, O, 0, dry) :- crushed(P, O).
% swallowed(K, A, Soak): food of kind K adds A units of stored length
% (potions are pushables now: a snake pushes them)
swallowed(K, A, dry) :- food_kind(K), food_units(A).
% soaks(Wh, Soak, W0, W, Wh2, Q): a head as wet as Wh, soaked to Soak by
% what it steps into, lays a segment wet W (wet if W0 is or the head is
% wet at all) and dries a little with the step: to Wh2 with chance Q
soaks(Wh, Soak, W0, W, Wh2, Q) :- soak(Wh), wettest(Wh, Soak, Wh1), laid(W0, Wh1, W), dries(Wh1, Wh2, Q).
wettest(A, B, C) :- soak_level(A, I), soak_level(B, J), K is max(I, J), soak_level(C, K).
soak_level(dry, 0). soak_level(wet, 1).
laid(W0, dry, W0).
laid(_, Wh, wet) :- soak(Wh), Wh \== dry.
dries(dry, dry, 1).
dries(wet, wet, Q) :- head_drying(D), Q is 1 - D.
dries(wet, dry, D) :- head_drying(D).
% damp(Wh, Wh2): fire next to a wet head dries it instead of killing it
damp(wet, dry).

% eat(A, S, S2): A units added to S, at most 2^N; past it nothing is added
eat(0, S, S).
eat(A, S, S2) :- A > 0, linear_top(L), S =< L, S2 is min(L, S + A).
eat(A, S, S) :- A > 0, doubled(S).

% payout(S, S2, L, Q): a step lays a segment holding L, leaving S2 of the
% stored length S, with chance Q
payout(0, 0, 0, 1).
payout(S, S, 0, Q) :- near(S), point_fade(F), Q is 1 - F.   % a point fades with a step
payout(S, S1, 0, F) :- near(S), point_fade(F), S1 is S + 1.
payout(S, S1, 1, 1) :- linear_top(T), between(1, T, S), S1 is S - 1.
payout(S, H, 1, Q) :- doubled(S), H is S // 2, Q is 2 / S.
payout(S, S, 1, Q) :- doubled(S), Q is 1 - 2 / S.

% the rates: ahead/3 steps forward, held back while a side arrow (or b,
% to breathe) is held;
% steer/3 follows an arrow
side(H, D) :- right(H, D).
side(H, D) :- left(H, D).
ahead(H, Q, R) :- snake_beat(B), right(H, A), left(H, C),
    key_dir(KA, A), key(KA, GA), key_dir(KC, C), key(KC, GC), key(breathe, GB), BQ is B * Q, R = BQ * (1 - GA) * (1 - GC) * (1 - GB).
steer(D, Q, R) :- snake_beat(B), key_dir(K, D), key(K, G), BQ is B * Q, R = BQ * G.

% A head with a body behind it, hd(In, Mode, S, O, Wh), faces away from its in
% port. It steps forward every beat; a side arrow turns it and steps it
% that way, as in snake.pl.
hd(I, go, S, O, Wh, G) + X => sn(I, H, L, W, 0, neck, G) + hd(B, go, S3, O2, Wh2, G2) @ R :-
    facing(I, H), dir(H), walk_in(X, O, O2, W0, A, Soak), G2 = earth, payout(S, S2, L, Q0), eat(A, S2, S3), soaks(Wh, Soak, W0, W, Wh2, Q1), Q is Q0 * Q1, back(H, B), swap, ahead(H, Q, R).
hd(I, go, S, O, Wh, G) + X => sn(I, D, L, W, 0, neck, G) + hd(B, go, S3, O2, Wh2, G2) @ R :-
    facing(I, H), dir(D), side(H, D), walk_in(X, O, O2, W0, A, Soak), G2 = earth, payout(S, S2, L, Q0), eat(A, S2, S3), soaks(Wh, Soak, W0, W, Wh2, Q1), Q is Q0 * Q1, back(D, B), swap, steer(D, Q, R).
% an object ahead is picked up or destroyed, and food swallowed, in place,
% on a beat
% (with a unit more to store, which pays the tail back for the beat)
hd(I, go, S, O, Wh, Ghd0) + fixed(obj(P)) => hd(I, go, S2, O2, Wh2, Ghd0) + floor @ R :- facing(I, H), dir(H), gulp(P, O, O2, A, Soak), A1 is A + 1, eat(A1, S, S2), wettest(Wh, Soak, Wh2), ahead(H, 1, R).
hd(I, go, S, O, Wh, Ghd0) + fixed(food(P)) => hd(I, go, S2, O, Wh, Ghd0) + floor @ R :- facing(I, H), dir(H), mouth(O), swallowed(P, A, _), A1 is A + 1, eat(A1, S, S2), ahead(H, 1, R).
% a neck, a head, spikes, a flame or a fire kill it (a body splices,
% see "neck and body")
hd(I, go, _, _, _, _) + X => fixed(dead) + X @ R :- facing(I, H), dir(H), kills_snake(X), remove(source), ahead(H, 1, R).
hd(I, go, _, _, _, _) + X => fixed(dead) + X @ R :- facing(I, H), dir(D), side(H, D), kills_snake(X), remove(source), steer(D, 1, R).
kills_snake(sn(_, _, _, _, _, neck, _)). kills_snake(hd(_, _, _, _, _, _)). kills_snake(lh(_, _, _, _, _)).
kills_snake(fixed(spikes)). kills_snake(fixed(fire(_))). kills_snake(m(_)). kills_snake(gas(plasma, _)).
% (a lone head or a veering one dies against any segment)
kills_lone(sn(_, _, _, _, _, _, _)). kills_lone(hd(_, _, _, _, _, _)). kills_lone(lh(_, _, _, _, _)).
kills_lone(fixed(spikes)). kills_lone(fixed(fire(_))). kills_lone(m(_)). kills_lone(gas(plasma, _)).   % (written out flat, so that the compiler unfolds it)
% A body segment ahead is spliced (see "neck and body"): the head moves into
% its cell and takes its in port, joined to the body's tail side, and the
% cell it leaves is a neck segment joined to the body's head side,
% diagonally. Where that join cannot be made the snake crashes.
hd(I, go, S, O, Wh, G) + sn(Xi, Xo, _, _, _, body, Gx) => sn(I, Hb, 0, W, 0, neck, G) + hd(Xi, go, S, O, Wh, Gx) @ R :- facing(I, H), dir(H), splice(I, H, Xi, Xo, Hb), laid(dry, Wh, W), swap, ahead(H, 1, R).
hd(I, go, S, O, Wh, G) + sn(Xi, Xo, _, _, _, body, Gx) => sn(I, Hb, 0, W, 0, neck, G) + hd(Xi, go, S, O, Wh, Gx) @ R :- facing(I, H), dir(D), side(H, D), splice(I, D, Xi, Xo, Hb), laid(dry, Wh, W), swap, steer(D, 1, R).
hd(I, go, _, _, _, _) + sn(Xi, Xo, L, W, Pu, body, Gsn1) => fixed(dead) + sn(Xi, Xo, L, W, Pu, body, Gsn1) @ R :- facing(I, H), dir(H), unspliced(I, H, Xi, Xo), remove(source), ahead(H, 1, R).
hd(I, go, _, _, _, _) + sn(Xi, Xo, L, W, Pu, body, Gsn1) => fixed(dead) + sn(Xi, Xo, L, W, Pu, body, Gsn1) @ R :- facing(I, H), dir(D), side(H, D), unspliced(I, D, Xi, Xo), remove(source), steer(D, 1, R).
% splice(I, D, Xi, Xo, Hb): a head with in port I moving D into a segment
% with ports Xi and Xo can splice, the cell it leaves pointing Hb at the
% segment's head-side partner: Xi orthogonal (the head's new in port), Xo
% at right angles to D (so that partner is diagonal to the head's cell),
% and Hb not I
splice(I, D, Xi, Xo, Hb) :- orth(I), orth(D), orth(Xi), back(D, Bk), Xi \== Bk, orth(Xo), Xo \== D, Xo \== Bk,
    offset(D, d(X1, Y1)), offset(Xo, d(X2, Y2)), X is X1 + X2, Y is Y1 + Y2, offset(Hb, d(X, Y)), Hb \== I.
unspliced(I, D, Xi, Xo) :- orth(I), orth(D), sport(Xi), sport(Xo), \+ spliceable(I, D, Xi, Xo).
spliceable(I, D, Xi, Xo) :- splice(I, D, Xi, Xo, _).

% A directed wall ahead bounces it (see "directed walls"): the reflected
% heading is to its left or right, and it veers that way on its next step,
% or straight back, and it stalls.
hd(I, go, S, O, Wh, Ghd0) + fixed(dw(K, N)) => hd(I, M, S2, O, Wh, Ghd0) + fixed(dw(K, N)) @ R :- facing(I, H), dir(H), bounced(N, H, M), bounce_count(M, S, S2), ahead(H, 1, R).
bounce_count(stall, S, S) :- head_count(S).
bounce_count(veer(V), S, S) :- head_count(S), member(V, [left, right]).
bounced(N, H, veer(left)) :- reflect(N, H, D), left(H, D).
bounced(N, H, veer(right)) :- reflect(N, H, D), right(H, D).
bounced(N, H, stall) :- reflect(N, H, D), back(H, D).
hd(I, veer(V), S, O, Wh, G) + floor => sn(I, D, L, W, 0, neck, G) + hd(B, go, S2, O, Wh2, earth) @ R :-
    facing(I, H), veers(V, H, D), dir(D), payout(S, S2, L, Q0), soaks(Wh, dry, dry, W, Wh2, Q1), back(D, B), swap, snake_beat(SB), R is SB * Q0 * Q1.
% (a veer takes the head onto bare floor only: anything else it could step
% into stalls it, which keeps the veer's tables small)
hd(I, veer(V), S, O, Wh, Ghd0) + X => hd(I, stall, S, O, Wh, Ghd0) + X @ R :- facing(I, H), veers(V, H, D), dir(D), veer_blocked(X), snake_beat(R).
veer_blocked(puddle(_)). veer_blocked(gas(K, _)) :- thin(K).
veer_blocked(fixed(gem)). veer_blocked(fixed(obj(_))). veer_blocked(fixed(door(_, _))). veer_blocked(fixed(food(_))).
hd(I, veer(V), _, _, _, _) + X => fixed(dead) + X @ R :- facing(I, H), veers(V, H, D), dir(D), kills_lone(X), remove(source), snake_beat(R).
hd(I, veer(V), S, O, Wh, Ghd0) + X => hd(I, stall, S, O, Wh, Ghd0) + X @ R :- facing(I, H), veers(V, H, D), dir(D), stalls(X, O), snake_beat(R).
hd(I, veer(V), S, O, Wh, Ghd0) + fixed(dw(K, N)) => hd(I, stall, S, O, Wh, Ghd0) + fixed(dw(K, N)) @ R :- facing(I, H), veers(V, H, D), dir(D), snake_beat(R).
veers(left, H, D) :- left(H, D).
veers(right, H, D) :- right(H, D).

% Anything else ahead stalls it. A stalled head stays put while the tail
% contracts a cell a beat, and counts the beats into S: one a beat up to
% 2^N, then doubling at 1/(S - 1) of the beat rate (S beats on average, the
% clock's delay included), up to 2^(N+K).
hd(I, go, S, O, Wh, Ghd0) + X => hd(I, stall, S, O, Wh, Ghd0) + X @ R :- facing(I, H), dir(H), blocks_head(X, O, S, Q), ahead(H, Q, R).
% blocks_head(X, O, S, Q): X stops a moving head holding O, with S stored,
% with chance Q: what stalls it, but a pushable object only when the push
% fails and a runner only when it does not bite (see "snake senses")
% (stalls/2 without pushable objects and runners, written out flat so that
% the compiler unfolds it)
blocks_head(fixed(K), _, _, 1) :- snake_wall(K), \+ pushable(K).
blocks_head(fixed(door(_, locked)), _, _, 1).
blocks_head(pipe(_), _, _, 1).
blocks_head(ground(_), _, _, 1). blocks_head(puddle(T), _, _, 1) :- terrain(T), T \== earth.   % (the snake keeps to bare earth)
blocks_head(fixed(imp(_, _)), _, _, 1).
blocks_head(fly(_, _, _), _, _, 1).
blocks_head(pp(_, _, _, _, _, _), _, _, 1).
blocks_head(ph(_, _, _, _, _), _, _, 1).
blocks_head(pj(_, _, _, _, _), _, _, 1).
blocks_head(rope(_, _, _, taut), _, _, 1).      % (taut rope bunches it)
blocks_head(rope(sheave, _, _, loose), _, _, 1).
blocks_head(bag(_, _, _, _, _, _, _), _, _, 1).
blocks_head(fixed(K), _, S, Q) :- pushable(K), shove(S, Q0), Q is 1 - Q0.
blocks_head(me(k(C, _, N, B), _, _, L, _, _), _, S, Q) :- bites(S, C, N, B, L, Q0), Q is 1 - Q0.
% pushing and biting, as chances a beat: weaker in a short snake
shove(S, Q) :- head_count(S), ( short(S) -> short_shove(Q) ; long_shove(Q) ).
bite(S, Q) :- head_count(S), ( short(S) -> short_bite(Q) ; long_bite(Q) ).
% bites(S, C, N, B, L, Q): a bite tried and landing on a runner of class C,
% with N in its off hand and buff B, at
% level L (see "combat"), a beat. (Its footing is left out: the runner's
% terrain in the bite's key made its table four times as large, and the
% cold compile ran out of stack.)
bites(S, C, N, B, L, Q) :- bite(S, Qt), defense(C, N, B, L, D), snake_attack(A), hit_chance(A, D, P), Q is Qt * P.
hd(I, go, S, O, Wh, Ghd0) + fixed(K) => hd(I, go, S, O, Wh, Ghd0) + fixed(imp(K, H)) @ R :- facing(I, H), dir(H), pushable(K), shove(S, Q), reset_clock(home), ahead(H, Q, R).
hd(I, go, S, O, Wh, Ghd0) + me(k(C, D, N, Bf), H, F, L, Fa, Mi) => hd(I, go, S, O, Wh, Ghd0) + me(k(C, D, N, Bf), H2, F, L, Fa, Mi) @ R :- facing(I, Hd), dir(Hd), bites(S, C, N, Bf, L, Q), bite_hp(Dm), hurt(N, H, Dm, H2), reset_clock(home), ahead(Hd, Q, R).
hd(I, go, S, _, _, Ghd0) + me(k(C, _, N, Bf), H, _, L, _, _) => hd(I, go, S, none, dry, Ghd0) + fixed(dead) @ R :- facing(I, Hd), dir(Hd), bites(S, C, N, Bf, L, Q), bite_hp(Dm), slain(N, H, Dm), remove(target), ahead(Hd, Q, R).
hd(I, stall, S, O, Wh, Ghd0) + X => hd(I, stall, S1, O, Wh, Ghd0) + X @ R :- dir(I), linear_top(L), S < L, S1 is S + 1, snake_beat(R).
hd(I, stall, S, O, Wh, Ghd0) + X => hd(I, stall, S2, O, Wh, Ghd0) + X @ R :- dir(I), doubled(S2), S is S2 // 2, snake_pace(P), R is P / (S - 1).
% stalls(X, O): what stops a head holding O
stalls(fixed(K), _) :- snake_wall(K).
stalls(fixed(door(_, locked)), _).
stalls(pipe(_), _). stalls(ground(_), _). stalls(puddle(T), _) :- terrain(T), T \== earth. stalls(fixed(imp(_, _)), _). stalls(fly(_, _, _), _).
stalls(me(_, _, _, _, _, _), _). stalls(pp(_, _, _, _, _, _), _).
stalls(ph(_, _, _, _, _), _). stalls(pj(_, _, _, _, _), _).
stalls(rope(_, _, _, _), _). stalls(bag(_, _, _, _, _, _, _), _).
% (the same without pipes, for the lone head's turn below; each list is
% flat, so that the compiler unfolds it)
stalls_solid(fixed(K), _) :- snake_wall(K).
stalls_solid(fixed(door(_, locked)), _).
stalls_solid(fixed(imp(_, _)), _). stalls_solid(ground(_), _). stalls_solid(puddle(T), _) :- terrain(T), T \== earth. stalls_solid(fly(_, _, _), _).
stalls_solid(me(_, _, _, _, _, _), _). stalls_solid(pp(_, _, _, _, _, _), _).
stalls_solid(ph(_, _, _, _, _), _). stalls_solid(pj(_, _, _, _, _), _).
stalls_solid(rope(_, _, _, taut), _). stalls_solid(rope(sheave, _, _, loose), _). stalls_solid(bag(_, _, _, _, _, _, _), _).
snake_wall(wall). snake_wall(rock). snake_wall(dead). snake_wall(bars). snake_wall(wood). snake_wall(drain). snake_wall(lamp). snake_wall(window).
snake_wall(K) :- plant(K).
snake_wall(wire(_, _)). snake_wall(eye(_, _, _)).
snake_wall(K) :- pushable(K).
snake_wall(K) :- debris(K).
snake_wall(vent(_)). snake_wall(guild(_, _)).

% The tail, on its beat: with L = 0 it contracts into the segment its out
% port points at, which becomes the tail, or into a stalled head, which
% becomes lone; with L = 1 it drops to L = 0. (A moving head and its tail
% keep the same beat, so a tail just behind a moving head waits for the
% head's step, which puts a segment between them; contracting into the
% moving head would leave a lone head that waits for an arrow.)
sn(null, D, 0, _, _, _, G) + sn(E, O, L, W, _, _, Gsn1) => Y + sn(null, O, L, W, 0, body, Gsn1) @ R :- dir(D), back(D, E), under(G, Y), snake_beat(R).   % (a new tail is body)
sn(null, D, 0, _, _, _, G) + hd(E, stall, S, O, _, Gh) => Y + lh(F, go, S0, O, Gh) @ R :- dir(D), back(D, E), under(G, Y), facing(E, F), S0 is max(0, S), snake_beat(R).
sn(null, O, 1, W, Pu, N0, Gsn0) + X => sn(null, O, 0, W, Pu, N0, Gsn0) + X @ R :- dir(0), snake_beat(R).

% A segment that flares into fire releases its bonds as it goes
% (release(home)): the ports pointing at it become null in the same event,
% so the part toward the head gains a tail at once and the part behind it
% has a front with a null out port, a headless piece, which goes through
% the death throes below. The release is best effort, and a head is left
% pointing at the fire (a head with a null in port is not a head but a
% lone head, lh, another state): it lets go on its next beat and is lone.
hd(I, _, S, O, _, G) + X => lh(F, go, S0, O, G) + X @ R :- dir(I), broken(X), facing(I, F), S0 is max(0, S), snake_beat(R).
% broken(X): what a port can be left pointing at when its partner burns,
% dies or goes
broken(fixed(fire(_))). broken(fixed(dead)). broken(floor). broken(puddle(_)). broken(ground(_)). broken(gas(_, _)).

% The death throes. A head that dies leaves a skull, fixed(dead), and keeps
% its bonds. A segment whose out port points at the skull, at a doomed
% cell, or at anything else its partner may have left (gone/1), becomes
% doomed, fixed(doom(0)), at doom_rate/1: body segments have no clock, so
% the pulse runs down the neck to the tail at about 60 cells a second. A
% segment whose out port is null, the front of a headless piece, is doomed
% too, so a piece without a head goes the same way. A doomed cell steps
% through doom(0) to doom(5) on a fast clock, flickering red and black
% (color/2), and becomes a burst, which throws fragments onto the floor
% next to it and becomes a fragment itself. Fragments wander and fade.
sn(_, O, _, _, _, _, _) + X => fixed(doom(0)) + X @ R :- dir(O), gone(X), doom_rate(R).
sn(_, null, _, _, _, _, _) + X => fixed(doom(0)) + X @ R :- dir(0), doom_rate(R).
fixed(doom(N)) + X => fixed(doom(N1)) + X @ R :- dir(0), N < 5, N1 is N + 1, doom_beat(R).
fixed(doom(5)) + X => fixed(burst) + X @ R :- dir(0), doom_beat(R).
fixed(burst) + floor => fixed(burst) + fixed(frag) @ R :- dir(Dn), orth(Dn), throw_frag(R).
fixed(burst) + X => fixed(frag) + X @ R :- dir(0), burst_end(R).
fixed(frag) + floor => floor + fixed(frag) @ R :- dir(Dn), orth(Dn), frag_step(R).
fixed(frag) + X => floor + X @ R :- dir(0), frag_decay(R).
% (a segment whose in port points at a doomed cell becomes doomed too, and
% a head dies: a cut neck kills the head; nothing else leaves a doomed
% cell on a segment's tail side)
sn(I, _, _, _, _, _, _) + fixed(doom(N)) => fixed(doom(0)) + fixed(doom(N)) @ R :- dir(I), doom_rate(R).
hd(I, _, _, _, _, _) + fixed(doom(N)) => fixed(dead) + fixed(doom(N)) @ R :- dir(I), remove(source), snake_beat(B), R is 10 * B.   % (a head acts on its beats: this outruns its own beat's reactions)
gone(fixed(dead)). gone(fixed(doom(_))). gone(fixed(burst)). gone(fixed(frag)).
gone(fixed(fire(_))). gone(floor). gone(puddle(_)). gone(ground(_)). gone(gas(_, _)).

% A lone head, lh(Face, Mode, S, O), is a snake of one cell. It steps the
% way of any arrow (into a pipe too, see below), laying the tail behind
% it, which costs a unit of S, and is a head with a body again. With S = 0
% it dies on its next beat. Blocked, it turns to face the way. It throws
% its object with t and uses it with u, as the runner does.
lh(_, go, S, O, G) + X => sn(null, D, 0, W, 0, body, G) + hd(B, go, S3, O2, Wh2, G2) @ R :-
    dir(D), S > 0, enter(X, O, O2, W0, A, Soak), G2 = earth, payout(S, S2, _, Q0), eat(A, S2, S3), soaks(dry, Soak, W0, W, Wh2, Q1), Q is Q0 * Q1, back(D, B), swap, steer(D, Q, R).
lh(_, go, 0, _, _) + X => fixed(dead) + X @ R :- dir(0), remove(source), snake_beat(R).
lh(_, go, _, _, _) + X => fixed(dead) + X @ R :- dir(D), kills_lone(X), remove(source), steer(D, 1, R).
lh(F, go, S, O, Glh0) + X => lh(D, go, S, O, Glh0) + X @ R :- dir(D), F \== D, stalls_solid(X, O), steer(D, 1, R).
lh(F, go, S, O, Glh0) + pipe(Q) => lh(D, go, S, O, Glh0) + pipe(Q) @ R :- dir(D), F \== D, segment(Q), \+ enters(Q, D), steer(D, 1, R).
lh(F, go, S, O, Glh0) + fixed(dw(K, N)) => lh(D, go, S, O, Glh0) + fixed(dw(K, N)) @ R :- dir(D), F \== D, steer(D, 1, R).
% only a lone head enters a pipe, along a straight segment's axis or into a
% junction from any side, and rides it as one cell (see "pipes")
lh(_, go, S, O, G) + pipe(Q) => Y + ph(Q, entered, S, O, D) @ R :- dir(D), under(G, Y), enters(Q, D), swap, steer(D, 1, R).
lh(F, go, S, O, Glh0) + floor => lh(F, go, S, none, Glh0) + fly(O, F, N) @ R :- dir(F), throwable(O), throw_range(N), pressed(throw, R).
lh(F, go, S, O, Glh0) + X => lh(F, go, S, L, Glh0) + Y @ R :- dir(F), works(O, F, X, Y, L), odds(O, Q), pressed(use, Q, R).
lh(F, go, S, O, Glh0) + X => lh(F, go, S, none, Glh0) + X @ R :- dir(F), acts_on(O, X), failed(O, none), odds(O, Q), Q1 is 1 - Q, pressed(use, Q1, R).
lh(F, go, S, O, Glh0) + X => lh(F, fumble, S, O, Glh0) + X @ R :- dir(F), acts_on(O, X), failed(O, O), odds(O, Q), Q1 is 1 - Q, pressed(use, Q1, R).
lh(F, fumble, S, O, Glh0) + X => lh(F, go, S, O, Glh0) + X @ R :- dir(F), fast(R).
% b, held: a head breathes puffs of venom onto the floor in front, a
% flammable poison gas (see "gases") that billows into a cloud
hd(I, M, S, O, Wh, Ghd0) + floor => hd(I, M, S, O, Wh, Ghd0) + gas(venom, earth) @ R :- facing(I, H), dir(H), S >= 0, reset_clock(home), pressed(breathe, R).   % (not when short)
lh(F, go, S, O, Glh0) + floor => lh(F, go, S, O, Glh0) + gas(venom, earth) @ R :- dir(F), reset_clock(home), pressed(breathe, R).

% --- snake senses ---------------------------------------------------------------
%
% Now and then (pulse_emit/1, once a second) the segment just ahead of the
% tail takes up a pulse from it (sn's last field; the tail itself is
% clocked, and a pulse held there would take its beats). A segment passes
% its pulse on to the segment its out port points at with chance q =
% pulse_pass/1 (0.5) and drops it otherwise, both at pulse_rate/1, so a
% pulse reaches the head of a snake of n cells with chance about
% q^(n - 2). A head with nothing stored (S = 0) that receives
% one gains a tail-proximity point, S = -1 and then -2, and each step
% fades a point with chance point_fade/1. A point gained changes the
% head's state, which starts its clock's delay again: the head loses the
% part of a beat it had waited, half a beat on average, while the tail
% keeps contracting. So that the snake keeps its length on average, the
% segment that passed the pulse takes a unit (L = 1) half the time, and
% the tail pauses a beat for it when it gets there (from a neck already
% holding a unit the pulse is spent). A pulse
% reaching a head that has
% units stored, or two points already, is spent. The snake is short while
% it holds a point: at q = 0.5, a snake of 4 or 5 cells is short most of
% the time and one of 8 seldom. A short snake cannot breathe venom, its
% head lights only the next cell, and it pushes and bites less often
% (shove/2, bite/2). A stalled head counts its beats up from its points,
% and a head going lone forgets them.
%
% A snake that is not short pushes any pushable object in front of it (a
% push a beat with chance long_shove/1, else it stalls, so a blocked object
% does not hold it forever) and bites a runner in front (bite_hp/1 hit
% points with chance long_bite/1 a beat, else it stalls).
%
% A runner holding a pick-axe in the first slot cuts the snake segment in
% front with u (the pick-axe's odds; it is kept): the segment is gone, and
% its partners let go of the floor left behind, so the snake splits as a
% flare splits it, the part with the head gaining a tail and the part
% behind going through the death throes. A lone head holding a pick-axe
% cuts the same way. (A release/1 in the cut, as the flare has, made the
% compiled attempt half as long again, 24,000 instructions at worst, and
% the compiler ran out of stack writing it.)
sn(I, O, L, W, 0, _, Gsn0) + sn(null, O2, L2, W2, P2, N1, Gsn1) => sn(I, O, L, W, 1, body, Gsn0) + sn(null, O2, L2, W2, P2, N1, Gsn1) @ R :- dir(I), orth(I), back(I, O2), pulse_emit(R).   % (a neck taking up a pulse is body)
sn(I, O, L, W, 1, N0, Gsn0) + sn(J, O2, L2, W2, 0, body, Gsn1) => sn(I, O, L, W, 0, N0, Gsn0) + sn(J, O2, L2, W2, 1, body, Gsn1) @ R :- dir(O), orth(O), back(O, J), pulse_rate(R0), pulse_pass(Q), R is R0 * Q.
% (a pulse passing into a neck segment turns it into body, and is used up
% doing so with chance pulse_spend/1)
sn(I, O, L, W, 1, N0, Gsn0) + sn(J, O2, L2, W2, 0, neck, Gsn1) => sn(I, O, L, W, 0, N0, Gsn0) + sn(J, O2, L2, W2, P, body, Gsn1) @ R :- dir(O), orth(O), back(O, J), pulse_spend(U), member(P-Q1, [1-(1 - U), 0-U]), pulse_rate(R0), pulse_pass(Q), R is R0 * Q * Q1.
sn(I, O, 0, W, 1, N0, Gsn0) + hd(J, M, S, Ob, Wh, Ghd1) => sn(I, O, L, W, 0, N0, Gsn0) + hd(J, M, S2, Ob, Wh, Ghd1) @ R :- dir(O), back(O, J), sensed(M, S, S2), S2 \== S, between(0, 1, L), pulse_rate(R0), pulse_pass(Q), R is R0 * Q / 2.
sn(I, O, L, W, 1, N0, Gsn0) + hd(J, M, S, Ob, Wh, Ghd1) => sn(I, O, L, W, 0, N0, Gsn0) + hd(J, M, S, Ob, Wh, Ghd1) @ R :- dir(O), back(O, J), spent(L, M, S), pulse_rate(R0), pulse_pass(Q), R is R0 * Q.
% spent(L, M, S): a pulse that changes nothing at the head, from a neck
% holding L
spent(L, M, S) :- between(0, 1, L), sensed(M, S, S).
spent(1, M, S) :- sensed(M, S, S2), S2 \== S.
sn(I, O, L, W, 1, N0, Gsn0) + X => sn(I, O, L, W, 0, N0, Gsn0) + X @ R :- dir(0), pulse_rate(R0), pulse_pass(Q), R is R0 * (1 - Q).
% (a stalled head is bunching: it spends the pulse)
sensed(M, S, S2) :- tied_mode(M), M \== stall, head_count(S), S =< 0, S2 is max(-2, S - 1).
sensed(M, S, S) :- tied_mode(M), head_count(S), ( S > 0 ; M == stall ).
% A cut is a fight (see "combat"): it hits with the logistic chance, and
% the weapon may break, hit or miss. A miss with the weapon kept spends
% the beat.
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + sn(_, _, _, _, _, Nk, Gs) => me(k(C, D2, N, Bf), H, F, L, Fa, Mi) + Y @ R :- dir(F), struck(C, D, N, Bf, L, hit, D2, Q), cut_leaves(Nk, Gs, Y), pressed(use, Q, R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + sn(I, O, Ls, W, Pu, N1, Gsn1) => me(k(C, none, N, Bf), H, F, L, Fa, Mi) + sn(I, O, Ls, W, Pu, N1, Gsn1) @ R :- dir(F), struck(C, D, N, Bf, L, miss, none, Q), pressed(use, Q, R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + sn(I, O, Ls, W, Pu, N1, Gsn1) => me(k(C, D, N, Bf), H, F, L, Fa, Mi) + sn(I, O, Ls, W, Pu, N1, Gsn1) @ R :- dir(F), struck(C, D, N, Bf, L, miss, D, Q), reset_clock(home), pressed(use, Q, R).
% struck(K, L, Res, K2, Q): a runner with kit K at level L attacking a
% snake with the weapon in its dominant hand has result Res (hit or miss)
% and kit K2 after (the weapon gone: it broke), with chance Q
struck(C, O, N, B, L, Res, O2, Q) :- weapon(O, _), attack(C, O, N, B, L, A), snake_defense(D), hit_chance(A, D, P), fought(O, P, Res, O2, Q).
% lone_struck(O, Res, O2, Q): the same for a lone head holding O
lone_struck(O, Res, O2, Q) :- weapon(O, W), snake_attack(A0), A is A0 + W, snake_defense(D), hit_chance(A, D, P), fought(O, P, Res, O2, Q).
fought(O, P, hit, O, Q) :- breaks(O, K), Q is P * (1 - K).
fought(O, P, hit, none, Q) :- breaks(O, K), Q is P * K.
fought(O, P, miss, O, Q) :- breaks(O, K), Q is (1 - P) * (1 - K).
fought(O, P, miss, none, Q) :- breaks(O, K), Q is (1 - P) * K.
% (the weapon is named in the body, not the pattern: the compiler works
% out the runner's keys from one state per value of every field a pattern
% tests, and a slot named there would make that many times as many)
lh(F, go, S, O, Glh0) + sn(_, _, _, _, _, N, Gs) => lh(F, go, S, O2, Glh0) + Y @ R :- dir(F), lone_struck(O, hit, O2, Q), cut_leaves(N, Gs, Y), pressed(use, Q, R).
lh(F, go, S, O, Glh0) + sn(I, Ou, L, W, Pu, N1, Gsn1) => lh(F, go, S, none, Glh0) + sn(I, Ou, L, W, Pu, N1, Gsn1) @ R :- dir(F), lone_struck(O, miss, none, Q), pressed(use, Q, R).
% the partners of a cut segment let go: the one behind, its out port
% pointing at the floor left, does the death throes (see "the snake"), and
% the one ahead, its in port pointing there, becomes a tail
sn(I, O, L, W, Pu, N0, Gsn0) + X => sn(null, O, L, W, Pu, N0, Gsn0) + X @ R :- dir(I), cut_off(X), doom_rate(R).
cut_off(floor).
% cut_leaves(N, G, Y): a cut segment, neck or body, on terrain G, leaves
% Y: a cut body leaves its terrain, a cut neck a doomed cell, whose doom runs to the head as well as
% to the tail (see "neck and body")
cut_leaves(body, G, Y) :- under(G, Y).
cut_leaves(neck, G, fixed(doom(0))) :- terrain(G).
lh(F, go, S, O, Glh0) + sn(I, Ou, L, W, Pu, N1, Gsn1) => lh(F, fumble, S, O, Glh0) + sn(I, Ou, L, W, Pu, N1, Gsn1) @ R :- dir(F), lone_struck(O, miss, O, Q), pressed(use, Q, R).

% --- neck and body ----------------------------------------------------------------
%
% Every segment is neck or body (sn's last field). The head lays neck
% segments; a new tail is body. A neck segment whose in port points at a
% body segment (or that is a tail) turns into body at neck_decay/1 a beat,
% so the neck shrinks from its tail end, and a tail-proximity pulse that
% passes into a neck segment turns it into body (and is used up one time
% in ten). The neck is drawn a little brighter. (Pulses pass, and a neck
% decays, only along orthogonal bonds: a diagonal bond, made by a splice,
% drops a pulse and holds a neck behind it, which keeps those rules' tables
% to four directions.)
%
% A neck is vulnerable: cutting a neck segment leaves a doomed cell, whose
% doom runs to the tail as usual and also toward the head (a segment whose
% in port points at a doomed cell is doomed, and a head whose in port
% does dies), and a head that runs into a neck segment, its own or another
% snake's, dies.
%
% A head that runs into a body segment X splices, as in ~/nematode: the
% head moves into X's cell and takes X's in port, so it goes on joined to
% the body toward X's tail; the cell it leaves becomes a neck segment
% whose in port is the head's old one and whose out port points at X's
% head-side partner. In one pair reaction only the head's cell and X's cell
% are written, so the partner's in port, still pointing at X's cell, is
% relinked by a second reaction between the new neck segment and it, at
% splice_link/1 (the neck points at it and it does not point back). The
% partner is diagonal to the head's old cell when X's out port is at right
% angles to the head's move, and segments bond diagonally for this (sport/1).
% Splicing into another snake exchanges the snakes' tails; a snake that
% crosses its own body closes the stretch from X's head-side partner to its
% old neck into a loop with no head and no tail, and goes on with the rest.
% When X's out port lies along the move, its partner is two cells from the
% head's old cell and in the cell X would be pushed into, so neither the
% join nor the push is possible, and the snake crashes and dies. (A push
% that keeps a segment's bonds needs diagonal bonds on both sides of it;
% it is left out.)
sn(I, O, L, W, Pu, neck, Gsn0) + sn(J, O2, L2, W2, Pu2, body, Gsn1) => sn(I, O, L, W, Pu, body, Gsn0) + sn(J, O2, L2, W2, Pu2, body, Gsn1) @ R :- dir(I), orth(I), back(I, O2), neck_rate(R).
sn(null, O, L, W, Pu, neck, Gsn0) + X => sn(null, O, L, W, Pu, body, Gsn0) + X @ R :- dir(0), neck_rate(R).
neck_rate(R) :- neck_decay(Q), snake_pace(P), R is Q * P.
sn(I, O, L, W, Pu, N, Gsn0) + sn(J, O2, L2, W2, Pu2, N2, Gsn1) => sn(I, O, L, W, Pu, N, Gsn0) + sn(Bk, O2, L2, W2, Pu2, N2, Gsn1) @ R :- dir(O), diagonal(O), back(O, Bk), J \== Bk, Bk \== O2, splice_link(R).

% --- fire -------------------------------------------------------------------------

% A flame, a fire or a burning snake segment next to a flammable fixture
% sets it alight, at ignite_rate/1 per burning neighbor; a burning fixture
% is fire(K), K what burns, and burns out to floor once its clock
% (burn_time/1) is up. A dry snake segment catches the same way but stays
% a live segment, with its ports and its unit: sn(In, Out, L, burning, Pu). It
% lights its own dry neighbors (along the body, across a coil, a wooden
% wall), dries out against a wet segment (which stays wet), goes out by
% itself at burn_out/1 a second, and flares into real fire,
% fixed(fire(snake)), at flare/1 a second, releasing its bonds, which
% splits the snake there (see "the snake"). A wet segment does not catch.
% A head next to a fire or a burning segment dies, leaving a skull.
fixed(K) + X => fixed(fire(K)) + X @ R :- dir(Dn), orth(Dn), flammable(K), igniter(X), ignite_rate(R).
sn(I, O, L, dry, Pu, N0, Gsn0) + X => sn(I, O, L, burning, Pu, N0, Gsn0) + X @ R :- dir(Dn), orth(Dn), igniter(X), ignite_rate(R).
sn(I, O, L, burning, Pu, N0, Gsn0) + X => sn(I, O, L, dry, Pu, N0, Gsn0) + X @ R :- dir(Dn), orth(Dn), wet_segment(X), quench_rate(R).
% (one cell changes, so these two are site reactions: the flare's release
% then reaches every partner, where a pair reaction's could not reach its
% other cell)
sn(I, O, L, burning, Pu, N0, Gsn0) => sn(I, O, L, dry, Pu, N0, Gsn0) @ R :- burn_out(R).
sn(_, _, _, burning, _, _, _) => fixed(fire(snake)) @ R :- release(home), flare(R).
hd(_, _, _, _, dry, _) + X => fixed(dead) + X @ R :- dir(Dn), orth(Dn), igniter(X), remove(source), ignite_rate(R).
hd(I, M, S, O, Wh, Ghd0) + X => hd(I, M, S, O, Wh2, Ghd0) + X @ R :- dir(Dn), orth(Dn), igniter(X), damp(Wh, Wh2), ignite_rate(R).   % (a wet head steams)
% (a head keeps its clock busy, so a burning segment, which has none, also
% kills the head next to it from its side)
sn(I, O, L, burning, Pu, N0, Gsn0) + X => sn(I, O, L, burning, Pu, N0, Gsn0) + fixed(dead) @ R :- dir(Dn), orth(Dn), snake_head(X), remove(target), ignite_rate(R).
sn(I, O, L, burning, Pu, N0, Gsn0) + hd(J, M, S, Ob, Wh, Ghd1) => sn(I, O, L, burning, Pu, N0, Gsn0) + hd(J, M, S, Ob, Wh2, Ghd1) @ R :- dir(Dn), orth(Dn), damp(Wh, Wh2), ignite_rate(R).
lh(_, _, _, _, _) + X => fixed(dead) + X @ R :- dir(Dn), orth(Dn), igniter(X), remove(source), ignite_rate(R).
fixed(fire(K)) + X => floor + X @ R :- dir(0), burns(K), beat(R).
igniter(m(_)). igniter(fixed(fire(_))). igniter(sn(_, _, _, burning, _, _, _)). igniter(gas(plasma, _)).
wet_segment(sn(_, _, _, wet, _, _, _)).
snake_head(hd(_, _, _, _, dry, _)). snake_head(lh(_, _, _, _, _)).   % (a wet head only steams)
burns(K) :- flammable(K).
burns(snake).
burns(rope).
burns(bag).

% --- terrain --------------------------------------------------------------------------
%
% Ground has a terrain: earth, paved, grass or mud. Bare earth is floor, as
% it always was; the others are ground(T), a top-level kind of its own.
% Puddles carry the terrain under them, puddle(T), and put it back when
% they go (under/2). The runner swaps places with the ground it steps onto,
% as with floor, so it carries no terrain: a strip it crosses shifts a cell
% back along its path. (Carrying it, the runner's tie and terrain as one
% field of 6 values, Pipeline had 445,519 states, which the native compiler
% built in 195 s and the browser's compiler did not; the terrain fields of
% gases, projectiles and the snake are there but always earth.) The snake,
% gases, projectiles, flames, thrown and pushed objects and fragments keep
% to bare earth: the snake stalls at other ground, gas does not spread onto
% it, an arrow waits before it and falls, a flame turns, a thrown object
% lands before it, a pushed object stops at it. Rope laid by a runner
% covers it (the cell is earth when the rope goes).
%
% Terrain slows the runner: a step into grass goes 0.85 of the beats it is
% tried, into mud half of them, and a beat that does not go is spent all
% the same (reset_clock/1); earth and paved ground are as before. The
% terrain bonuses of a fight (footing/3: mud -1 attack and defense, paved
% +1 defense) are in the helper sums, but a runner does not know the
% ground under it, so its fights count earth.
%
% Water: a puddle on earth soaks in and leaves mud (puddle_mud/2); on grass
% it soaks in more slowly, and more often it is simply absorbed, leaving
% the grass; on mud it is absorbed; on paved ground it stays. Mud dries to
% grass, or back to earth, slowly (mud_dries/2).
terrain(earth). terrain(paved). terrain(grass). terrain(mud).
% under(G, Y): what a mover standing on terrain G leaves when it goes
under(earth, floor).
under(T, ground(T)) :- terrain(T), T \== earth.
% bare(X, G): X is bare ground of terrain G
bare(floor, earth).
bare(ground(T), T) :- terrain(T), T \== earth.
% laid_on(X, G): what a new mover (an arrow, a gas) can be put on, and the
% terrain it stands on: bare ground, or a thin gas, which it replaces
laid_on(floor, earth).
laid_on(ground(T), T) :- terrain(T), T \== earth.
laid_on(gas(K, G), G) :- thin(K), terrain(G).
% earthy(X, G): bare earth, or a thin gas on it, for gases and projectiles
% (which keep to earth: carrying the terrain on them too made the
% compiler's analysis twice as long and its memory too much for the
% browser)
earthy(floor, earth).
earthy(gas(K, earth), earth) :- thin(K).
% stepped_on(X, G): the terrain under X, for a mover entering X (a gem, a
% door, an object or rope lies on earth)
stepped_on(floor, earth).
stepped_on(ground(T), T) :- terrain(T), T \== earth.
stepped_on(gas(_, G), G) :- terrain(G).
stepped_on(puddle(G), G) :- terrain(G).
stepped_on(fixed(_), earth).
stepped_on(rope(_, _, _, _), earth).
% entered(X, G, Y, G2): a mover on G stepping into X leaves Y behind and
% stands on G2: bare ground, or a thin gas, which takes its place
entered(floor, G, Y, earth) :- under(G, Y).
entered(ground(T), G, Y, T) :- terrain(T), T \== earth, under(G, Y).
entered(gas(K, Gx), G, gas(K, G), Gx) :- thin(K), terrain(G).
% pace_into(X, Q): a runner steps into X on Q of the beats it tries (the
% terrain it steps onto slows it); slowed_into(X, Q): the beats that go by
pace_into(floor, 1). pace_into(ground(T), Q) :- pace_on(T, Q). pace_into(gas(K, G), 1) :- thin(K), terrain(G).
slowed_into(ground(T), Q) :- pace_on(T, Qp), Qp < 1, Q is 1 - Qp.
% pace_on(G, Q): the share of the beats a runner's step from G goes
pace_on(earth, 1). pace_on(paved, 1). pace_on(grass, 0.85). pace_on(mud, 0.5).
puddle_mud(earth, 0.2). puddle_mud(grass, 0.05).          % water turning the ground under it into mud, a second
puddle_soak(grass, 0.15). puddle_soak(mud, 0.1).          % water absorbed, leaving the ground as it was, a second
mud_dries(grass, 0.01). mud_dries(earth, 0.01).           % mud turning to grass or earth, a second
puddle(T) => ground(mud) @ R :- puddle_mud(T, R).
puddle(T) => ground(T) @ R :- puddle_soak(T, R).
ground(mud) => ground(grass) @ R :- mud_dries(grass, R).
ground(mud) => floor @ R :- mud_dries(earth, R).

% --- day and night, and plants ---------------------------------------------------------
%
% Two time bases follow a day of day_length/1 seconds, which starts at
% noon: sun, a sinusoid peaking at noon, and daylight, the sun clipped
% (3 sun - 1, kept between 0 and 1): full while the sun is above 2/3, none
% while it is below 1/3, and a smooth ramp between, so that a 120 s day
% has 47 s of full day, 47 s of night, and 13 s of dawn and of dusk. The
% sun drives the plants' rates; daylight drives the light that comes from
% the sky (see "light"), and no rule.
%
% Plants: trees and bushes spread onto fertile ground next to them (bare
% earth, grass or mud; not paving) at rates that follow the sun: a little
% by night, most at noon. Mud grows into a bush now and then, as it dries
% to grass or earth. A blade (pick-axe, sword or dagger) cuts a tree into a stick,
% which can be picked up, and a bush into a herb, which can be pushed.
% Plants and herbs burn.
day_length(120).                            % seconds in a day
time_basis(sun, T, sinusoidal(T, D, 0)) :- day_length(D).
time_basis(daylight, T, min(1, max(0, 3 * sinusoidal(T, D, 0) - 1))) :- day_length(D).
plant(tree). plant(bush).
cutting(tree, obj(stick)). cutting(bush, herb).
fertile(floor). fertile(ground(grass)). fertile(ground(mud)).
grow(tree, 0.002, 0.01).                    % spreading onto a fertile neighbor, per bond: by night, and at noon
grow(bush, 0.004, 0.02).
mud_bush(0.003).                            % mud growing into a bush, a second
fixed(P) + X => fixed(P) + fixed(P) @ R :- dir(Dn), orth(Dn), plant(P), fertile(X), grow(P, Lo, Hi), basis(sun, S), R = Lo + (Hi - Lo) * S.
ground(mud) => fixed(bush) @ R :- mud_bush(R).

% --- wind, and pushable runners -------------------------------------------------------
%
% Wind is a gas with a heading, gas(wind(D), _): it is born, dies and
% spreads as any gas does (gaseous/5), and drifts toward D at wind_drift/1,
% fast, so a puff from a fan, fixed(vent(wind(D))), streams downwind and
% thins out. It is not poisonous and does not burn. Now and then (gust/1
% per bond) it gives what is downwind of it an impulse toward D: a
% pushable object takes it as a push does (see "pushing"), a runner is
% shoved (below), and a loose unit of rope goes taut, a tension that
% travels along the rope as any does (see "rope").
%
% Runners are pushable (snakes are not). A runner holding no rope that
% takes an impulse (from wind, a moving pushable object, a strong runner
% walking into it, or a door it walks through) is shoved: its impulse
% field becomes D, and on the pipe clock it goes one cell toward D and
% lands there, or lands where it is when something stops it (passing the
% impulse on to a pushable object it meets, and killed by spikes or a
% fire). Its facing, kit, hit points, level and faction are untouched (a
% door faces the runner it pushes on the way through). An impulse passes
% from a pushable object to a runner with the chance passes/3 gives for a
% runner's mass (3).
mass(runner, 3).
wind_drift(12).                             % wind drifting downwind, per bond
gust(0.5).                                  % wind giving what is downwind an impulse, per bond
gas(wind(D), G) + floor => floor + gas(wind(D), G) @ R :- dir(D), wind_drift(R).
gas(wind(D), G) + fixed(K) => gas(wind(D), G) + fixed(imp(K, D)) @ R :- dir(D), pushable(K), gust(R).
gas(wind(D), G) + me(k(C, Dh, N, Bf), H, F, L, Fa, _) => gas(wind(D), G) + me(k(C, Dh, N, Bf), H, F, L, Fa, D) @ R :- dir(D), free_flag(N, Fl), Fv is Fl, gust(G0), R is G0 * Fv.
gas(wind(D), G) + rope(line, I, O, loose) => gas(wind(D), G) + rope(line, I, O, taut) @ R :- dir(D), gust(R).
% an impulse meets a runner holding no rope, which takes it or not by mass
fixed(imp(Kp, D)) + me(k(C, Dh, N, Bf), H, F, L, Fa, _) => fixed(Kp) + me(k(C, Dh, N, Bf), H, F, L, Fa, D) @ R :- dir(D), free_flag(N, Fl), Fv is Fl, passes(Kp, runner, Q), fast(F0), R is F0 * Q * Fv.
fixed(imp(Kp, D)) + me(k(C, Dh, N, Bf), H, F, L, Fa, Mi) => fixed(Kp) + me(k(C, Dh, N, Bf), H, F, L, Fa, Mi) @ R :- dir(D), free_flag(N, Fl), Fv is Fl, passes(Kp, runner, Q), fast(F0), R is F0 * (1 - Q) * Fv.
% a strong runner walking into a runner holding no rope shoves it
me(k(C, Dh, N, Bf), H, F, L, Fa, Mi) + me(k(C2, D2, N2, Bf2), H2, F2, L2, Fa2, _) => me(k(C, Dh, N, Bf3), H, D, L, Fa, Mi) + me(k(C2, D2, N2, Bf2), H2, F2, L2, Fa2, D) @ R :- dir(D), free_flag(N2, Fl), Fv is Fl, strain(runner, N, Bf, Bf3, Q), Q2 is Q * Fv, reset_clock(home), arrow(D, Q2, R).
% free_flag(K, B): 1 for a runner holding no rope, 0 for one holding it (as
% a number in the rate, so that the compiler keys the shove on it rather
% than on the shoved runner's kit)
free_flag(N, 1) :- free(N).
free_flag(N, 0) :- holding(N, _, _).
% the shove: a cell on into bare ground or a thin gas, landing there; stopped
% by anything else, landing in place
me(K, H, F, L, Fa, D) + X => X + me(K, H, F, L, Fa, none) @ R :- dir(D), pace_into(X, _), swap, pipe_beat(R).
me(K, H, F, L, Fa, D) + fixed(J) => me(K, H, F, L, Fa, none) + fixed(imp(J, D)) @ R :- dir(D), passes(runner, J, Q), pipe_beat(B0), R is B0 * Q.
me(K, H, F, L, Fa, D) + fixed(J) => me(K, H, F, L, Fa, none) + fixed(J) @ R :- dir(D), passes(runner, J, Q), pipe_beat(B0), R is B0 * (1 - Q).
me(k(_, _, _, Bf), _, _, _, _, D) + X => fixed(dead) + X @ R :- dir(D), lethal(X, Bf), remove(source), pipe_beat(R).
me(K, H, F, L, Fa, D) + X => me(K, H, F, L, Fa, none) + X @ R :- dir(D), shove_stop(X), pipe_beat(R).
shove_stop(fixed(K)) :- solid(K).
shove_stop(fixed(food(_))).
shove_stop(fixed(K)) :- harmless_fixture(K).
shove_stop(puddle(_)). shove_stop(pipe(_)). shove_stop(m(_)). shove_stop(fly(_, _, _)). shove_stop(rope(_, _, _, _)).
shove_stop(me(_, _, _, _, _, _)). shove_stop(pp(_, _, _, _, _, _)). shove_stop(hd(_, _, _, _, _, _)). shove_stop(lh(_, _, _, _, _)).
shove_stop(sn(_, _, _, _, _, _, _)). shove_stop(ph(_, _, _, _, _)). shove_stop(pj(_, _, _, _, _)).
shove_stop(bag(_, _, _, _, _, _, _)).
harmless_fixture(gem). harmless_fixture(door(_, _)). harmless_fixture(imp(_, _)). harmless_fixture(guild(_, _)).

% --- the bag ------------------------------------------------------------------------
%
% A bag, bag(S1, S2, S3, S4, S5, S6, M), is a pushable cell holding up to six
% inventory objects, a queue filled from S1 (bag_slot/1: an object a hand
% holds, or none; no debuff and no held rope). M is its impulse: none, or
% the direction it was pushed. Any runner pushes it (it is light), an
% impulse passes to and from it by mass (bag_mass/1) as between pushable
% fixtures, wind pushes it, and it does not go into pipes. Facing it, the
% key that turns a hand (d for the dominant hand, o for the other, g for
% either) takes S1 into that hand if it is empty, and the rest move up; a
% hand that holds an object puts it in the first empty slot, so taking and
% putting back cycles through the contents. A runner takes only what its
% class may hold (usable_as/3). A bag catches fire as a crate does, and
% burns with what it holds; a snake stalls at it. (16^6 x 5, about 84
% million bag states: the compiler never lists them, since cell/1 states a
% bag as six independent one-slot goals, and the rules that read the slots
% are lowered to code.)
bag_slot(none).
bag_slot(O) :- storable(O).
storable(O) :- hand_of(O, dom).
storable(shield). storable(copper_key). storable(brass_key). storable(iron_key). storable(food).
storable(lockpick). storable(health). storable(unknown).
bag_imp(none).
bag_imp(D) :- orth(D).
bag_mass(2).
bag_count(S1, S2, S3, S4, S5, S6, N) :- in_bag(S1, A1), in_bag(S2, A2), in_bag(S3, A3), in_bag(S4, A4), in_bag(S5, A5), in_bag(S6, A6), N is A1 + A2 + A3 + A4 + A5 + A6.
in_bag(none, 0). in_bag(O, 1) :- storable(O).
% bag_passes(J, Q): an impulse passes from a bag to the pushable J with
% chance Q, or from K to a bag (bag_takes/2), as passes/3 between fixtures
bag_passes(J, Q) :- mass(J, M2), bag_mass(M1), friction(Mu), Q is min(1, 2 * M1 / (M1 + M2)) * (1 - Mu).
bag_takes(K, Q) :- pushable(K), mass(K, M1), bag_mass(M2), friction(Mu), Q is min(1, 2 * M1 / (M1 + M2)) * (1 - Mu).
% pushing: a runner walking into a bag at rest gives it an impulse
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + bag(S1, S2, S3, S4, S5, S6, none) => me(k(C, D, N, Bf), H, Dr, L, Fa, Mi) + bag(S1, S2, S3, S4, S5, S6, Dr) @ R :- dir(Dr), reset_clock(home), arrow(Dr, R).
% moving: a cell on into floor, a puddle or a gas, where its impulse is spent
bag(S1, S2, S3, S4, S5, S6, D) + X => floor + bag(S1, S2, S3, S4, S5, S6, none) @ R :- dir(D), slides(X), fast(R).
% meeting a pushable fixture: the impulse passes on, or is spent
bag(S1, S2, S3, S4, S5, S6, D) + fixed(J) => bag(S1, S2, S3, S4, S5, S6, none) + fixed(imp(J, D)) @ R :- dir(D), bag_passes(J, Q), fast(F), R is F * Q.
bag(S1, S2, S3, S4, S5, S6, D) + fixed(J) => bag(S1, S2, S3, S4, S5, S6, none) + fixed(J) @ R :- dir(D), bag_passes(J, Q), fast(F), R is F * (1 - Q).
% anything else stops it
bag(S1, S2, S3, S4, S5, S6, D) + fixed(J) => bag(S1, S2, S3, S4, S5, S6, none) + fixed(J) @ R :- dir(D), fixture(J), \+ pushable(J), fast(R).
bag(S1, S2, S3, S4, S5, S6, D) + X => bag(S1, S2, S3, S4, S5, S6, none) + X @ R :- dir(D), halts(X), fast(R).
bag(S1, S2, S3, S4, S5, S6, D) + bag(T1, T2, T3, T4, T5, T6, M) => bag(S1, S2, S3, S4, S5, S6, none) + bag(T1, T2, T3, T4, T5, T6, M) @ R :- dir(D), fast(R).
% a moving bag meets a runner holding no rope, which takes the impulse or
% not by mass (see "pushable runners")
bag(S1, S2, S3, S4, S5, S6, D) + me(k(C, Dh, N, Bf), H, F, L, Fa, _) => bag(S1, S2, S3, S4, S5, S6, none) + me(k(C, Dh, N, Bf), H, F, L, Fa, D) @ R :- dir(D), free_flag(N, Fl), Fv is Fl, bag_passes(runner, Q), fast(F0), R is F0 * Q * Fv.
bag(S1, S2, S3, S4, S5, S6, D) + me(k(C, Dh, N, Bf), H, F, L, Fa, Mi) => bag(S1, S2, S3, S4, S5, S6, none) + me(k(C, Dh, N, Bf), H, F, L, Fa, Mi) @ R :- dir(D), free_flag(N, Fl), Fv is Fl, bag_passes(runner, Q), fast(F0), R is F0 * (1 - Q) * Fv.
% a moving pushable fixture meets a bag at rest
fixed(imp(K, D)) + bag(S1, S2, S3, S4, S5, S6, none) => fixed(K) + bag(S1, S2, S3, S4, S5, S6, D) @ R :- dir(D), bag_takes(K, Q), fast(F), R is F * Q.
fixed(imp(K, D)) + bag(S1, S2, S3, S4, S5, S6, none) => fixed(K) + bag(S1, S2, S3, S4, S5, S6, none) @ R :- dir(D), bag_takes(K, Q), fast(F), R is F * (1 - Q).
% a thrown object lands before it; a rider in a straight pipe bounces off it
fly(O, D, _) + bag(S1, S2, S3, S4, S5, S6, M) => Z + bag(S1, S2, S3, S4, S5, S6, M) @ R :- dir(D), dropped(O, Z), fast(R).
pp(S, K, H, L, Fa, D) + bag(S1, S2, S3, S4, S5, S6, M) => pp(S, K, H, L, Fa, B) + bag(S1, S2, S3, S4, S5, S6, M) @ R :- dir(D), straight(S), back(D, B), pipe_beat(R).
ph(S, entered, Z, O, D) + bag(S1, S2, S3, S4, S5, S6, M) => ph(S, entered, Z, O, B) + bag(S1, S2, S3, S4, S5, S6, M) @ R :- dir(D), straight(S), back(D, B), pipe_beat(R).
% wind
gas(wind(D), G) + bag(S1, S2, S3, S4, S5, S6, none) => gas(wind(D), G) + bag(S1, S2, S3, S4, S5, S6, D) @ R :- dir(D), gust(R).
% fire: it catches from a flame, a fire, a burning segment or plasma, and
% burns with what it holds
bag(_, _, _, _, _, _, _) + X => fixed(fire(bag)) + X @ R :- dir(Dn), orth(Dn), igniter(X), ignite_rate(R).
% taking: an empty hand takes S1, and the rest move up
me(k(C, Kc1, N, Bf), H, F, L, Fa, Mi) + bag(S1, S2, S3, S4, S5, S6, none) => me(k(C, O2, N, Bf), H, F, L, Fa, Mi) + bag(S2, S3, S4, S5, S6, none, none) @ R :- Kc1 == none, dir(F), usable_as(C, S1, O2), hand_of(O2, dom), dom_keys(R).
me(k(C, D, Kc2, Bf), H, F, L, Fa, Mi) + bag(S1, S2, S3, S4, S5, S6, none) => me(k(C, D, S1, Bf), H, F, L, Fa, Mi) + bag(S2, S3, S4, S5, S6, none, none) @ R :- Kc2 == none, dir(F), usable(C, S1), hand_of(S1, off), off_keys(1, R).
% putting: a held object goes in the first empty slot (a clause for each
% fill: the slots before it only tested as full, and copied)
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + bag(none, none, none, none, none, none, none) => me(k(C, none, N, Bf), H, F, L, Fa, Mi) + bag(D, none, none, none, none, none, none) @ R :- dir(F), storable(D), hand_of(D, dom), dom_keys(R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + bag(S1, none, none, none, none, none, none) => me(k(C, none, N, Bf), H, F, L, Fa, Mi) + bag(S1, D, none, none, none, none, none) @ R :- dir(F), S1 \== none, storable(D), hand_of(D, dom), dom_keys(R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + bag(S1, S2, none, none, none, none, none) => me(k(C, none, N, Bf), H, F, L, Fa, Mi) + bag(S1, S2, D, none, none, none, none) @ R :- dir(F), S1 \== none, S2 \== none, storable(D), hand_of(D, dom), dom_keys(R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + bag(S1, S2, S3, none, none, none, none) => me(k(C, none, N, Bf), H, F, L, Fa, Mi) + bag(S1, S2, S3, D, none, none, none) @ R :- dir(F), S1 \== none, S2 \== none, S3 \== none, storable(D), hand_of(D, dom), dom_keys(R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + bag(S1, S2, S3, S4, none, none, none) => me(k(C, none, N, Bf), H, F, L, Fa, Mi) + bag(S1, S2, S3, S4, D, none, none) @ R :- dir(F), S1 \== none, S2 \== none, S3 \== none, S4 \== none, storable(D), hand_of(D, dom), dom_keys(R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + bag(S1, S2, S3, S4, S5, none, none) => me(k(C, none, N, Bf), H, F, L, Fa, Mi) + bag(S1, S2, S3, S4, S5, D, none) @ R :- dir(F), S1 \== none, S2 \== none, S3 \== none, S4 \== none, S5 \== none, storable(D), hand_of(D, dom), dom_keys(R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + bag(none, none, none, none, none, none, none) => me(k(C, D, none, Bf), H, F, L, Fa, Mi) + bag(N, none, none, none, none, none, none) @ R :- dir(F), storable(N), hand_of(N, off), off_keys(1, R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + bag(S1, none, none, none, none, none, none) => me(k(C, D, none, Bf), H, F, L, Fa, Mi) + bag(S1, N, none, none, none, none, none) @ R :- dir(F), S1 \== none, storable(N), hand_of(N, off), off_keys(1, R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + bag(S1, S2, none, none, none, none, none) => me(k(C, D, none, Bf), H, F, L, Fa, Mi) + bag(S1, S2, N, none, none, none, none) @ R :- dir(F), S1 \== none, S2 \== none, storable(N), hand_of(N, off), off_keys(1, R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + bag(S1, S2, S3, none, none, none, none) => me(k(C, D, none, Bf), H, F, L, Fa, Mi) + bag(S1, S2, S3, N, none, none, none) @ R :- dir(F), S1 \== none, S2 \== none, S3 \== none, storable(N), hand_of(N, off), off_keys(1, R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + bag(S1, S2, S3, S4, none, none, none) => me(k(C, D, none, Bf), H, F, L, Fa, Mi) + bag(S1, S2, S3, S4, N, none, none) @ R :- dir(F), S1 \== none, S2 \== none, S3 \== none, S4 \== none, storable(N), hand_of(N, off), off_keys(1, R).
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + bag(S1, S2, S3, S4, S5, none, none) => me(k(C, D, none, Bf), H, F, L, Fa, Mi) + bag(S1, S2, S3, S4, S5, N, none) @ R :- dir(F), S1 \== none, S2 \== none, S3 \== none, S4 \== none, S5 \== none, storable(N), hand_of(N, off), off_keys(1, R).

% a bomb lying next to fire goes off, a burst of plasma (which sets off
% bombs next to it at once); a bomb's blast destroys a bag next to it,
% contents and all
fixed(obj(bomb)) + X => gas(plasma, earth) + X @ R :- dir(Dn), orth(Dn), igniter(X), ignite_rate(R).
fixed(obj(bomb)) + gas(plasma, G) => gas(plasma, earth) + gas(plasma, G) @ R :- dir(Dn), orth(Dn), gas_ignite(R).
bag(_, _, _, _, _, _, _) + gas(plasma, G) => gas(plasma, earth) + gas(plasma, G) @ R :- dir(Dn), orth(Dn), gas_ignite(R).

% --- water --------------------------------------------------------------------------

% a drain puts puddles down on the floor next to it and soaks them up again
fixed(drain) + X => fixed(drain) + puddle(T) @ R :- dir(Dn), orth(Dn), bare(X, T), drain_fill(R).
fixed(drain) + puddle(T) => fixed(drain) + Y @ R :- dir(Dn), orth(Dn), under(T, Y), drain_soak(R).
% a fire boils a puddle next to it into steam
puddle(_) + fixed(fire(K)) => gas(steam, earth) + fixed(fire(K)) @ R :- dir(Dn), orth(Dn), boil_rate(R).

% --- gases ----------------------------------------------------------------------------
%
% A gas particle, gas(K), is the lightest thing on the board. Each kind
% says, in gaseous(K, Birth, Death, Diffuse, Mass), how it lives: it takes
% a random walk onto floor neighbors at Diffuse per bond, puts a copy of
% itself onto a floor neighbor at Birth per bond, and vanishes at Death.
% Death outweighs four births, so a puff is a subcritical birth-death
% process: it billows, flickering in and out at its edge, and dies away,
% faster where it is crowded (a particle hemmed in by its own cloud has no
% floor to spawn into). A kind in passes_gas/1 also swaps places with a
% particle of another kind, at Diffuse times min(1, M1 / M2), so heavy
% gases push through light ones and light ones seep slowly past heavy
% ones; the rest keep apart.
%
% Anything can pass through or break up a gas: the runner swaps places
% with it (open/1 and thin/1 below), a sliding crate, a thrown object, a
% projectile, a snake's head and a flame that is not set alight scatter it
% (the cell they leave is bare floor). Steam comes from a flame going out
% in a puddle and from a fire boiling a puddle next to it. Vents,
% fixed(vent(K)), cracks in the rock, puff gas K onto their floor
% neighbors. Flammable gases (fumes, venom) next to a flame, a fire, a burning segment or
% plasma catch, at gas_ignite/1, and become plasma, gas(plasma): a hot,
% brief burning gas that lights fumes and wooden fixtures next to it as
% fast (so a cloud of fumes goes up all at once), hurts a runner next to
% it (see "hit points"), kills the runner or a snake that walks into it,
% and kills a dry head next to it as fire does. Poison gases and venom
% poison a runner next to them.
gas(K, G) + floor => floor + gas(K, G) @ R :- dir(Dn), orth(Dn), gaseous(K, _, _, R, _).
gas(K, G) + floor => gas(K, G) + gas(K, G) @ R :- dir(Dn), orth(Dn), gaseous(K, R, _, _, _).
gas(K, G) + X => Y + X @ R :- dir(0), under(G, Y), gaseous(K, _, R, _, _).
gas(K, Ggas0) + gas(J, Ggas1) => gas(J, Ggas0) + gas(K, Ggas1) @ R :- dir(Dn), orth(Dn), passes_gas(K), gaseous(J, _, _, _, M2), J \== K,
    gaseous(K, _, _, D, M1), R is D * min(1, M1 / M2).
gas(K, Ggas0) + X => gas(plasma, Ggas0) + X @ R :- dir(Dn), orth(Dn), flammable_gas(K), igniter(X), gas_ignite(R).
fixed(K) + gas(plasma, Ggas1) => fixed(fire(K)) + gas(plasma, Ggas1) @ R :- dir(Dn), orth(Dn), flammable(K), gas_ignite(R).   % (plasma lights fixtures as fast)
fixed(vent(K)) + floor => fixed(vent(K)) + gas(K, earth) @ R :- dir(Dn), orth(Dn), vent_rate(R).
% what a walker, a thrown object or a fired arrow passes into: bare floor, or
% a gas it can go through (thin/1: anything but plasma)
open(floor).
open(gas(K, _)) :- thin(K).
thin(K) :- gaseous(K, _, _, _, _), K \== plasma.
inert(K) :- thin(K), \+ flammable_gas(K).
% what a pushed object slides into, splashing or scattering it
slides(floor). slides(puddle(_)). slides(gas(_, _)).

% --- projectiles ------------------------------------------------------------------
%
% A projectile, pj(Kind, Mode, A, T), flies over the floor in a straight
% line and falls to the floor at pj_decay/1 a second. It is the one thing
% in Pipeline that moves along all 8 directions. It puts out a flame it
% flies into (both are gone), bounces off walls and the other things
% pj_wall/1 lists, and waits beside anything else. There are two kinds.
%
% ray: a photon (models/test/photons.pl). It steps in its direction A.
% Meeting an obstacle it stalls, and looks at the two cells beside the
% blocked direction with two pair reactions (A -/+ 1 for a diagonal
% heading, its orthogonal components; A -/+ 2 for an orthogonal one),
% first the anticlockwise one (open or seen), then the clockwise one, which
% sends it off: an obstacle on one side only turns it two directions away
% from that side, on both sides or neither it reverses.
%
% bres: a line follower (models/test/bresenham.pl) with a program of two
% steps, A and A + T, T 0, 1 or 7 eighths of a turn: T = 0 is straight,
% and the others alternate an orthogonal and a diagonal step, slopes 1:2
% and 2:1, 24 programs in all. A move takes the next step and negates T.
% Blocked on an orthogonal step it reflects the whole program at once in
% the surface square to that step; blocked on a diagonal step it stalls and
% looks at the step's two orthogonal components as a ray does: one side
% only is a flat surface along the other, and it negates the component
% across it; both or neither reverse both components. A staircase reflects
% it as a flat wall or a corner would.
pj(Kr, go, A, 0, G) + X => Y + pj(Kr, go, A, 0, G2) @ V :- ray_kind(Kr), dir(A), earthy(X, G2), under(G, Y), pj_speed(V).   % (over bare ground, and through gas, which it scatters)
pj(K, go, A, T, G) + m(_) => Y + floor @ V :- dir(A), pj_turn(K, T), under(G, Y), pj_speed(V).
pj(Kr, go, A, 0, Gpj0) + X => pj(Kr, stall, A, 0, Gpj0) + X @ V :- ray_kind(Kr), dir(A), pj_wall(X), pj_speed(V).
pj(Kr, stall, A, 0, Gpj0) + X => pj(Kr, open, A, 0, Gpj0) + X @ S :- bare(X, _), ray_kind(Kr), dir(L), ray_sides(A, L, _), pj_scan(S).
pj(Kr, stall, A, 0, Gpj0) + X => pj(Kr, seen, A, 0, Gpj0) + X @ S :- ray_kind(Kr), dir(L), ray_sides(A, L, _), pj_seen(X), pj_scan(S).
pj(Kr, open, A, 0, Gpj0) + X => pj(Kr, go, E, 0, Gpj0) + X @ S :- bare(X, _), ray_kind(Kr), dir(R), ray_sides(A, _, R), ray_bounce(A, o, o, E), pj_scan(S).
pj(Kr, open, A, 0, Gpj0) + X => pj(Kr, go, E, 0, Gpj0) + X @ S :- ray_kind(Kr), dir(R), ray_sides(A, _, R), pj_seen(X), ray_bounce(A, o, w, E), pj_scan(S).
pj(Kr, seen, A, 0, Gpj0) + X => pj(Kr, go, E, 0, Gpj0) + X @ S :- bare(X, _), ray_kind(Kr), dir(R), ray_sides(A, _, R), ray_bounce(A, w, o, E), pj_scan(S).
pj(Kr, seen, A, 0, Gpj0) + X => pj(Kr, go, E, 0, Gpj0) + X @ S :- ray_kind(Kr), dir(R), ray_sides(A, _, R), pj_seen(X), ray_bounce(A, w, w, E), pj_scan(S).
pj(bres, go, A, T, G) + X => Y + pj(bres, go, B, T2, G2) @ V :- dir(A), bres_move(A, T, B, T2), earthy(X, G2), under(G, Y), pj_speed(V).
pj(bres, go, A, T, Gpj0) + X => pj(bres, go, A2, T2, Gpj0) + X @ V :- dir(A), pj_wall(X), bres_square(A, T, A2, T2), pj_speed(V).
pj(bres, go, A, T, Gpj0) + X => pj(bres, stall, A, T, Gpj0) + X @ V :- dir(A), pj_wall(X), diagonal(A), pj_turn(bres, T), pj_speed(V).
pj(bres, stall, A, T, Gpj0) + X => pj(bres, open, A, T, Gpj0) + X @ S :- bare(X, _), dir(L), bres_left(A, L), pj_turn(bres, T), pj_scan(S).
pj(bres, stall, A, T, Gpj0) + X => pj(bres, seen, A, T, Gpj0) + X @ S :- dir(L), bres_left(A, L), pj_turn(bres, T), pj_seen(X), pj_scan(S).
pj(bres, open, A, T, Gpj0) + X => pj(bres, go, A2, T2, Gpj0) + X @ S :- bare(X, _), dir(R), bres_off(A, T, o, o, R, A2, T2), pj_scan(S).
pj(bres, open, A, T, Gpj0) + X => pj(bres, go, A2, T2, Gpj0) + X @ S :- dir(R), pj_seen(X), bres_off(A, T, o, w, R, A2, T2), pj_scan(S).
pj(bres, seen, A, T, Gpj0) + X => pj(bres, go, A2, T2, Gpj0) + X @ S :- bare(X, _), dir(R), bres_off(A, T, w, o, R, A2, T2), pj_scan(S).
pj(bres, seen, A, T, Gpj0) + X => pj(bres, go, A2, T2, Gpj0) + X @ S :- dir(R), pj_seen(X), bres_off(A, T, w, w, R, A2, T2), pj_scan(S).
% a directed wall reflects a projectile in one reaction (see "directed walls")
pj(Kr, go, A, 0, Gpj0) + fixed(dw(K, N)) => pj(Kr, go, A2, 0, Gpj0) + fixed(dw(K, N)) @ V :- ray_kind(Kr), dir(A), reflect(N, A, A2), pj_speed(V).
pj(bres, go, A, T, Gpj0) + fixed(dw(K, N)) => pj(bres, go, A2, T2, Gpj0) + fixed(dw(K, N)) @ V :- dir(A), reflect_program(N, A, T, A2, T2), pj_speed(V).
pj(_, _, _, _, earth) => floor @ R :- pj_decay(R).
% an arrow flying into a runner wounds it (arrow_hit/1 of the times; else
% it waits beside it), arrow_hp/1 hit points
pj(ray, go, A, 0, G) + me(k(C, D, N, Bf), H, F, L, Fa, Mi) => Y + me(k(C, D, N, Bf), H2, F, L, Fa, Mi) @ V :- dir(A), arrow_hp(Dm), hurt(N, H, Dm, H2), under(G, Y), arrow_hit(Q), pj_speed(V0), V is V0 * Q.
pj(ray, go, A, 0, G) + me(k(_, _, N, _), H, _, _, _, _) => Y + fixed(dead) @ V :- dir(A), arrow_hp(Dm), slain(N, H, Dm), under(G, Y), remove(target), arrow_hit(Q), pj_speed(V0), V is V0 * Q.
% a dart (a ranger's poisoned quiver) flying into a runner poisons it, as
% often as an arrow wounds; the dart is used up, the buff cleared, and what
% the off hand held is put down where the dart was
pj(dart, go, A, 0, G) + me(k(C, D, N, _), H, F, L, Fa, Mi) => Y + me(k(C, D, poisoned, none), H, F, L, Fa, Mi) @ V :- dir(A), off_held(N), N \== poisoned, left_by(N, G, Y), arrow_hit(Q), pj_speed(V0), V is V0 * Q.
% an arrow cuts the rope it flies into, and flies on (see "rope")
pj(Kr, go, A, 0, Gpj0) + rope(K, _, _, _) => pj(Kr, go, A, 0, Gpj0) + Y @ V :- ray_kind(Kr), dir(A), cut_rope(K, Y), pj_speed(V).
pj(bres, go, A, T, Gpj0) + rope(K, _, _, _) => pj(bres, go, A, T, Gpj0) + Y @ V :- dir(A), pj_turn(bres, T), cut_rope(K, Y), pj_speed(V).
% pj_wall(X): what a projectile bounces off, and what a stalled one sees
% as an obstacle: fixtures, puddles, pipes, snake segments and other
% projectiles. Next to anything else that is not floor (a player, a head,
% a flame it is not flying into) it waits, until the cell clears or it
% falls to the floor. (Listing every kind would cost about 15 cases per
% rule and direction instead of 5.)
pj_wall(bag(_, _, _, _, _, _, _)). pj_wall(fixed(K)) :- undirected(K). pj_wall(puddle(_)). pj_wall(pipe(_)). pj_wall(sn(_, _, _, _, _, _, _)). pj_wall(pj(_, _, _, _, _)).
% pj_seen(X): what a stalled projectile's looks take for an obstacle: the
% same, with every fixture (a directed wall too) one case, which keeps the
% looks' tables from keying on the fixture
pj_seen(bag(_, _, _, _, _, _, _)). pj_seen(fixed(_)). pj_seen(puddle(_)). pj_seen(pipe(_)). pj_seen(sn(_, _, _, _, _, _, _)). pj_seen(pj(_, _, _, _, _)).
turn8(D, K, E) :- direction(D), E is (D + K) mod 8.
% the fixtures without a direction (all but dw/2)
undirected(wall). undirected(rock). undirected(gem). undirected(spikes). undirected(dead).
undirected(bars). undirected(wood). undirected(drain). undirected(fire(_)). undirected(lamp). undirected(window).
undirected(K) :- plant(K).
undirected(obj(O)) :- droppable(O).
undirected(food(_)). undirected(guild(_, _)). undirected(door(_, _)). undirected(wire(_, _)). undirected(eye(_, _, _)).
undirected(K) :- pushable(K).
undirected(K) :- debris(K).
undirected(vent(_)).
diagonal(A) :- direction(A), A mod 2 =:= 1.
% a ray's two looks: anticlockwise and clockwise of A
ray_sides(A, L, R) :- diagonal(A), turn8(A, -1, L), turn8(A, 1, R).
ray_sides(A, L, R) :- orth(A), turn8(A, -2, L), turn8(A, 2, R).
ray_bounce(A, w, o, E) :- turn8(A, 2, E).
ray_bounce(A, o, w, E) :- turn8(A, -2, E).
ray_bounce(A, w, w, E) :- turn8(A, 4, E).
ray_bounce(A, o, o, E) :- turn8(A, 4, E).
% a line follower's move: the next step, and the turn negated
bres_move(A, T, B, T2) :- direction(A), pj_turn(bres, T), turn8(A, T, B), T2 is (8 - T) mod 8.
% an orthogonal step A blocked: reflect in the surface square to it
bres_square(A, T, A2, T2) :- orth(A), pj_turn(bres, T), turn8(A, 4, A2), T2 is (8 - T) mod 8.
% the first look: the anticlockwise component L of the blocked diagonal step A
bres_left(A, L) :- diagonal(A), turn8(A, -1, L).
% the second look, at the clockwise component R, the first having found
% Ls and the second Rs (w an obstacle, o open): a surface along R (an
% obstacle at L only) takes A to A + 2; along L, to A - 2; else a reversal
bres_off(A, T, w, o, R, A2, T2) :- diagonal(A), pj_turn(bres, T), turn8(A, 1, R), turn8(A, 2, A2), T2 is (8 - T) mod 8.
bres_off(A, T, o, w, R, A2, T2) :- diagonal(A), pj_turn(bres, T), turn8(A, 1, R), turn8(A, 6, A2), T2 is (8 - T) mod 8.
bres_off(A, T, w, w, R, A2, T) :- diagonal(A), pj_turn(bres, T), turn8(A, 1, R), turn8(A, 4, A2).
bres_off(A, T, o, o, R, A2, T) :- diagonal(A), pj_turn(bres, T), turn8(A, 1, R), turn8(A, 4, A2).

% --- directed walls -----------------------------------------------------------------
%
% A castle wall, fixed(dw(Kind, N)), carries its outward normal N, one of
% the 8 directions; Kind is outer (a diagonal piece is drawn as a rounded,
% convex buttress) or inner (a diagonal piece is a sharp, concave corner).
% The kinds differ only in their look. Everything treats a directed wall as
% a wall, but a projectile or a moving snake head that meets one reflects
% off it in that one pair reaction, reading the normal, with no stall and
% no looks. A heading X that meets the wall against its normal (more than
% a quarter turn from N, so X . N < 0) is reflected specularly, in the
% mirror at right angles to N: X goes to 2N + 4 - X (mod 8), so head on it
% reverses. A heading that meets it along or away from the normal (from
% behind, or grazing it) reverses. A line follower reflects its whole
% program in the same mirror (a mirror reverses the turn), or reverses it.
% A snake head bounced to its left or right veers that way on its next
% step (veer(left), veer(right)); one sent back stalls.
reflect(N, X, Y) :- against(N, X), Y is (2 * N + 4 - X) mod 8.
reflect(N, X, Y) :- along(N, X), turn8(X, 4, Y).
reflect_program(N, A, T, A2, T2) :- against(N, A), pj_turn(bres, T), A2 is (2 * N + 4 - A) mod 8, T2 is (8 - T) mod 8.
reflect_program(N, A, T, A2, T) :- along(N, A), pj_turn(bres, T), turn8(A, 4, A2).
% the eighths of a turn between two directions, 0 to 4
apart(N, X, K) :- direction(N), direction(X), K0 is (X - N) mod 8, K is min(K0, 8 - K0).
against(N, X) :- apart(N, X, K), K >= 3.
along(N, X) :- apart(N, X, K), K =< 2.

% --- rope ----------------------------------------------------------------------
%
% A coil of rope is an object (coil, in the dominant hand). A rope is a
% polymer on all 8 directions, a chain of units rope(Kind, In, Out,
% Tension) joined by the bonds of the pair r: each unit's in port points at
% the unit behind it, toward the end that may be tied to an object, and
% its out port at the unit ahead. Kind is line (a unit inside the rope),
% end (a unit whose port holds an object or a runner: neither points back,
% so these units keep still) or sheave (a pulley the rope is threaded
% through). Tension is loose or taut.
%
% A runner holds rope in its off hand, held(Place, Tension, A): the
% runner stands in the rope in place of a unit, and the units next to it
% point their ports at it (the runner has no port and does not know where
% they are). Place is end (one unit points at it) or middle (two do);
% Tension is the tension of one more unit of rope, held in the runner.
%
% Picking up: o or g with a unit (not a sheave) in front moves the runner
% onto the unit's cell in its place, and the unit's ports say the place
% (one null port: end, both set: middle); the unit's neighbors already
% point at that cell. Whatever the off hand held is put down in the cell
% the runner leaves.
%
% Tying: u with a coil, facing anything, steps the runner back a cell
% (onto floor) and leaves a unit in the cell it left, its in port toward
% what the runner faced and its out port toward the runner, which now
% holds rope (end, loose). A crate or a stone block there holds the rope
% (tieable/1); anything else lets go of it at once, and the rope has a
% free end.
%
% Dropping: o (or g, with the dominant hand empty) with bare floor in
% front, or a step onto bare ground
% from the middle of a rope, steps the runner into that cell and leaves a
% unit with both ports null in the cell it left; the neighbors that point
% at that cell link to it (link_rate/1: an out port pointing at it sets
% its in port, an in port its out port).
%
% Walking at an end: only a loose runner steps. A step lays a unit in the
% cell it leaves, its out port toward the runner and its in port null for
% the moment; the unit the step left behind still points at that cell,
% and links to the new unit at link_rate/1, far faster than anything else
% here (a unit whose port points at a new unit's null port links to it,
% turning the new unit around if the port toward it is an in port). The
% new unit takes the runner's loose tension and the runner becomes taut,
% so each step adds one unit of extension, and a taut runner cannot step:
% it cannot make taut rope while a taut rope holds it. A taut runner with
% a coil in its dominant hand pays the coil out at once, which makes it
% loose. A runner walking into a pulley threads the rope through it, the
% same way: the two change places and the pulley joins the rope as a
% sheave.
%
% Sliding: a step into the cell of a unit that points back at the runner
% changes places with it. The unit's port that pointed at the runner now
% points at it in its new cell (the step's direction), its other port
% starts null and is linked by the neighbor that points at it, if any; the
% unit's other partner points at the runner now. The place is middle if
% the unit's other port was set, end if not.
%
% A runner holding rope opens no doors, is not shoved, and lets go of the
% rope when it enters a pipe, catches a debuff or dies.
%
% Tension: neighboring units swap their tensions at commute/1 (fast), and so
% do a runner and the units that point at it, so the extension wanders
% along the rope and a mostly loose rope pulls back little. A taut unit
% uses up its extension in one of three ways:
%   - a unit next to a taut runner holding an end hauls the runner back
%     into its cell (haul/1) and is gone, the runner taking its tension;
%   - the first unit, tied to a crate or a stone block, pulls the object
%     into its cell (pull_rate/1 divided by the mass) and is gone;
%   - a taut unit at a free end frays away like a snake's tail
%     (fray_rate/1, no clock), or, for a sheave, slips off and leaves the
%     pulley behind.
% Every one of these removes one unit and one unit of extension, so the
% loose units of a rope (the runner's own counted) stay as many as they
% were: pulling a crate a cell takes back a cell of what the runner added.
%
% Movement: loose units inside the rope wriggle into floor at wriggle/1
% per bond, carrying their bonds (carry/2: the move must leave both
% partners in reach). Taut units move only when the move straightens them
% (straighten/1 per bond), so taut rope pulls straight. Ends and sheaves
% keep still.
%
% Breaking: a taut unit bent through a right angle around a corner (a
% wall, rock or other solid cell at the inside of the bend, corner/1)
% snaps (snap_rate/1); a sheave never does. Rope burns: fire next to a unit
% sets it alight at once and it is fire(rope), which burns along the rope
% (a sheave's pulley does not burn). A blade in hand cuts a unit (and is
% kept), an arrow cuts the unit it flies into, and a snake's head breaks
% through loose rope (a taut rope or a sheave bunches it). A unit whose
% partner is gone lets go of it (its port becomes null) at let_go/1.

commute(30).                                % tensions swapping along a bond, a second
link_rate(300).                             % a laid unit linking to the rope
let_go(60).                                 % a port letting go of what is not its partner
haul(12).                                   % a taut rope hauling its taut runner back, a second
pull_rate(12).                              % pulling a tied object, divided by its mass
fray_rate(6).                               % a taut free end fraying
wriggle(0.1).                               % a loose unit wriggling, per bond
straighten(2).                              % a taut unit straightening, per bond
snap_rate(3).                               % a taut unit snapping at a corner, per corner
tieable(crate). tieable(block).             % what holds a rope (and can be pulled by it)
threads(held_end_loose, pulley).   % a runner holding a loose end threads a pulley it walks into
frail(line). frail(end).                    % units a snake breaks through, a blade or fire cuts
hauls(line). hauls(end).                    % units that haul, pull and snap (not sheaves)
cut_rope(line, floor). cut_rope(end, floor). cut_rope(sheave, fixed(pulley)).
frays(line, floor). frays(end, floor). frays(sheave, fixed(pulley)).
% what a runner treads on with a step that lays rope
treads(floor).
treads(ground(_)).
treads(gas(K, _)) :- thin(K).
treads(puddle(_)).
treads(fixed(gem)) :- gain(gems, 1).
% place_of(I, O, P): a unit with ports I and O, picked up, puts the runner
% at place P
place_of(I, O, middle) :- direction(I), direction(O), I \== O.
place_of(null, O, end) :- rport(O).
place_of(I, null, end) :- direction(I).
% the off-hand keys (o and g), with the rate's chance Q
off_keys(Q, R) :- beat(B), key(off, G1), key(get, G2), BQ is B * Q, R = BQ * G1 + BQ * G2.

% picking up, tying and dropping
me(k(C, D, N, Bf), H, F, L, Fa, Mi) + rope(Kr, I, O, T) => Y + me(k(C, D, Hr, Bf), H, F, L, Fa, Mi) @ R :- dir(F), frail(Kr), put_down(N, Y), place_of(I, O, P), swap, held(P, T, Hr), off_keys(1, R).
me(k(C, Kc1, Kc2, Bf), H, F, L, Fa, Mi) + X => rope(end, F, Bk, loose) + me(k(C, none, held_end_loose, Bf), H, F, L, Fa, Mi) @ R :- Kc1 == coil, Kc2 == none, dir(Bk), back(F, Bk), laid_on(X, _), swap, pressed(use, R).
me(k(C, D, Hr, Bf), H, F, L, Fa, Mi) + floor => rope(line, null, null, T) + me(k(C, D, none, Bf), H, F, L, Fa, Mi) @ R :- dir(F), held(_, T, Hr), swap, drop_keys(D, R).
% (g drops the dominant hand's object first)
drop_keys(none, R) :- off_keys(1, R).
drop_keys(D, R) :- hand_of(D, dom), pressed(off, R).
me(k(C, Dh, N, Bf), H, F, L, Fa, Mi) + X => rope(line, null, null, T) + me(k(C, Dh, none, Bf), H, D, L, Fa, Mi) @ R :- dir(D), holding(N, middle, T), bare(X, _), swap, arrow(D, R).
% a loose runner holding an end steps: it lays its loose unit and is taut
% (a unit of extension); into a pulley, the unit laid is a sheave
me(k(C, Dh, Kc1, Bf), H, F, L, Fa, Mi) + X => rope(end, null, D, loose) + me(k(C, Dh, held_end_taut, Bf), H, D, L, Fa, Mi) @ R :- Kc1 == held_end_loose, dir(D), treads(X), swap, arrow(D, R).
me(k(C, Dh, Kc1, Bf), H, F, L, Fa, Mi) + fixed(pulley) => rope(sheave, null, D, loose) + me(k(C, Dh, held_end_taut, Bf), H, D, L, Fa, Mi) @ R :- Kc1 == held_end_loose, dir(D), swap, arrow(D, R).
% sliding along the rope
me(k(C, Dh, N, Bf), H, F, L, Fa, Mi) + rope(Kr, I, O, Tu) => rope(Kr, I2, O2, Tu) + me(k(C, Dh, Hr, Bf), H, D, L, Fa, Mi) @ R :- dir(D), frail(Kr), holding(N, _, T), slid(D, I, O, I2, O2, P), held(P, T, Hr), swap, arrow(D, R).
% slid(D, I, O, I2, O2, P): a unit with ports I and O, one pointing back
% along D at the runner, slid onto by a step D, has ports I2 and O2 and
% leaves the runner at place P
slid(D, I, O, D, null, P) :- back(D, I), rport(O), O \== I, ( O == null -> P = end ; P = middle ).
slid(D, I, O, null, D, P) :- back(D, O), rport(I), I \== O, ( I == null -> P = end ; P = middle ).

% a laid unit links to a unit pointing at it: an out port pointing at a
% null in port, or an in port at a null out port, sets that port; a port
% pointing at a unit whose other port is the null one turns it around
rope(K, I, O, T) + rope(K2, null, O2, T2) => rope(K1, I, O, T) + rope(K2, Bk, O2, T2) @ R :- dir(O), back(O, Bk), O2 \== Bk, inside(K, K1), link_rate(R).
rope(K, I, O, T) + rope(K2, I2, null, T2) => rope(K1, I, O, T) + rope(K2, I2, Bk, T2) @ R :- dir(I), back(I, Bk), I2 \== Bk, inside(K, K1), link_rate(R).
rope(K, I, O, T) + rope(K2, null, O2, T2) => rope(K, I, O, T) + rope(K2, O2, Bk, T2) @ R :- dir(I), back(I, Bk), direction(O2), O2 \== Bk, link_rate(R).
rope(K, I, O, T) + rope(K2, I2, null, T2) => rope(K, I, O, T) + rope(K2, Bk, I2, T2) @ R :- dir(O), back(O, Bk), direction(I2), I2 \== Bk, link_rate(R).
inside(line, line). inside(end, line). inside(sheave, sheave).
% a unit holding an object or a runner is an end
rope(line, I, O, T) + X => rope(end, I, O, T) + X @ R :- dir(O), holder(X), link_rate(R).
rope(line, I, O, T) + X => rope(end, I, O, T) + X @ R :- dir(I), holder(X), link_rate(R).
rope(line, I, O, T) + fixed(C) => rope(end, I, O, T) + fixed(C) @ R :- dir(I), tieable(C), link_rate(R).
holder(me(k(_, _, N, _), _, _, _, _, _)) :- holding(N, _, _).
% ports let go of what a partner leaves behind when it goes: an in port
% of floor, a snake's segment (a head broke through) or a fixture that
% holds no rope (fire, a skull, a pulley, an object being pushed away); an
% out port of floor, a snake's segment or any fixture; either of a runner
% holding no rope, or of a unit that points neither back nor nowhere.
% (Only these: listing every kind of cell a port might be left pointing
% at made a case for each kind in each of the 8 directions, some 500
% cases in all. A port left pointing at anything else lets go when that
% cell becomes one of these, or when its unit moves.)
rope(K, I, O, T) + floor => rope(K, null, O, T) + floor @ R :- dir(I), let_go(R).
rope(K, I, O, T) + fixed(J) => rope(K, null, O, T) + fixed(J) @ R :- dir(I), \+ tieable(J), let_go(R).
rope(K, I, O, T) + sn(A, B, C, D, E, N1, Gsn1) => rope(K, null, O, T) + sn(A, B, C, D, E, N1, Gsn1) @ R :- dir(I), let_go(R).
rope(K, I, O, T) + rope(K2, I2, O2, T2) => rope(K, null, O, T) + rope(K2, I2, O2, T2) @ R :- dir(I), back(I, Bk), O2 \== Bk, O2 \== null, I2 \== null, let_go(R).
rope(K, I, O, T) + me(k(Cm, Dm, Nm, Bf), H, F, L, Fa, Mi) => rope(K, null, O, T) + me(k(Cm, Dm, Nm, Bf), H, F, L, Fa, Mi) @ R :- dir(I), free(Nm), let_go(R).
rope(K, I, O, T) + floor => rope(K, I, null, T) + floor @ R :- dir(O), let_go(R).
rope(K, I, O, T) + fixed(J) => rope(K, I, null, T) + fixed(J) @ R :- dir(O), let_go(R).
rope(K, I, O, T) + sn(A, B, C, D, E, N1, Gsn1) => rope(K, I, null, T) + sn(A, B, C, D, E, N1, Gsn1) @ R :- dir(O), let_go(R).
rope(K, I, O, T) + me(k(Cm, Dm, Nm, Bf), H, F, L, Fa, Mi) => rope(K, I, null, T) + me(k(Cm, Dm, Nm, Bf), H, F, L, Fa, Mi) @ R :- dir(O), free(Nm), let_go(R).
rope(K, I, O, T) + rope(K2, I2, O2, T2) => rope(K, I, null, T) + rope(K2, I2, O2, T2) @ R :- dir(O), I2 \== null, back(O, Bk), I2 \== Bk, O2 \== null, let_go(R).

% a taut runner holding an end, with a coil in its dominant hand, pays it
% out at once: the coil is used up and the runner is loose, one more loose
% unit. (Written from the rope's side, which has no clock, so that it
% does not wait for the runner's beat.)
rope(K, I, O, T) + me(k(C, Kc1, Kc2, Bf), H, F, L, Fa, Mi) => rope(K, I, O, T) + me(k(C, none, held_end_loose, Bf), H, F, L, Fa, Mi) @ R :- Kc1 == coil, Kc2 == held_end_taut, dir(O), link_rate(R).
rope(K, I, O, T) + me(k(C, Kc1, Kc2, Bf), H, F, L, Fa, Mi) => rope(K, I, O, T) + me(k(C, none, held_end_loose, Bf), H, F, L, Fa, Mi) @ R :- Kc1 == coil, Kc2 == held_end_taut, dir(I), link_rate(R).
% tension swaps along the rope, and between a runner and the units that
% point at it
rope(K, I, O, T) + rope(K2, I2, O2, T2) => rope(K, I, O, T2) + rope(K2, I2, O2, T) @ R :- dir(O), back(O, I2), T \== T2, commute(R).
rope(K, I, O, T) + me(k(Cm, Dm, Nm, Bf), H, F, L, Fa, Mi) => rope(K, I, O, T2) + me(k(Cm, Dm, Hr, Bf), H, F, L, Fa, Mi) @ R :- dir(O), holding(Nm, P, T2), tension(T), T \== T2, held(P, T, Hr), commute(R).
rope(K, I, O, T) + me(k(Cm, Dm, Nm, Bf), H, F, L, Fa, Mi) => rope(K, I, O, T2) + me(k(Cm, Dm, Hr, Bf), H, F, L, Fa, Mi) @ R :- dir(I), holding(Nm, P, T2), tension(T), T \== T2, held(P, T, Hr), commute(R).

% a taut rope hauls its taut runner at an end back, and pulls a tied crate
% or block
rope(K, I, O, T) + me(k(Cm, Dm, Kc1, Bf), H, F, L, Fa, Mi) => me(k(Cm, Dm, Hr, Bf), H, F, L, Fa, Mi) + floor @ R :- Kc1 == held_end_taut, dir(O), hauls(K), tension(T), held(end, T, Hr), swap, haul(R).
rope(K, I, O, T) + me(k(Cm, Dm, Kc1, Bf), H, F, L, Fa, Mi) => me(k(Cm, Dm, Hr, Bf), H, F, L, Fa, Mi) + floor @ R :- Kc1 == held_end_taut, dir(I), hauls(K), tension(T), held(end, T, Hr), swap, haul(R).
rope(K, I, O, taut) + fixed(C) => fixed(C) + floor @ R :- dir(I), hauls(K), tieable(C), mass(C, M), pull_rate(P), R is P / M.
% a taut free end frays (one rule for a null in port, one for a null out port)
rope(K, null, O, taut) + X => Y + X @ R :- dir(0), frays(K, Y), fray_rate(R).
rope(K, I, null, taut) + X => Y + X @ R :- dir(0), I \== null, frays(K, Y), fray_rate(R).

% loose units wriggle; taut ones straighten
rope(line, _, _, loose) + floor => floor + rope(line, _, _, loose) @ R :- dir(_), carry(home:r, neighbor:r), wriggle(R).
rope(line, I, O, taut) + floor => floor + rope(line, _, _, taut) @ R :- dir(D), straighter(I, O, D), carry(home:r, neighbor:r), straighten(R).
% straighter(I, O, D): a unit with ports I and O that moves a cell toward D
% keeps both partners in reach and opens the angle between its ports
straighter(I, O, D) :- direction(I), direction(O), shifted(I, D, I2), shifted(O, D, O2), apart(I, O, K), apart(I2, O2, K2), K2 > K.
shifted(P, D, P2) :- offset(P, d(X1, Y1)), offset(D, d(X2, Y2)), X is X1 - X2, Y is Y1 - Y2, offset(P2, d(X, Y)).

% a taut unit bent through a right angle around a corner snaps
rope(K, I, O, taut) + X => floor + X @ R :- dir(M), hauls(K), bend_mid(I, O, M), corner(X), snap_rate(R).
bend_mid(I, O, M) :- direction(I), direction(O), (O - I) mod 8 =:= 2, M is (I + 1) mod 8.
bend_mid(I, O, M) :- direction(I), direction(O), (I - O) mod 8 =:= 2, M is (O + 1) mod 8.
corner(fixed(wall)). corner(fixed(rock)). corner(fixed(dw(_, _))). corner(fixed(wood)).

% fire next to rope, on any of the 8 sides (rope bonds diagonally too),
% catches as fast as flammable gas and burns it through (a sheave's
% pulley does not burn)
rope(K, _, _, _) + X => fixed(fire(rope)) + X @ R :- dir(_), frail(K), igniter(X), gas_ignite(R).

% --- eyes and wires -------------------------------------------------------------

% (an invisible runner is not seen)
fixed(eye(D, N, armed)) + me(k(C, Dh, No, Bf), H, F, L, Fa, Mi) => fixed(eye(D, N, seen)) + me(k(C, Dh, No, Bf), H, F, L, Fa, Mi) @ R :- dir(Dn), orth(Dn), N > 0, buffed(Bf), Bf \== invis, fast(R).
fixed(eye(D, N, seen)) + fixed(wire(E, off)) => fixed(eye(D, N1, spent)) + fixed(wire(E, on)) @ R :-
    dir(D), orth(E), N > 0, N1 is N - 1, fast(R).
fixed(eye(D, N, spent)) + floor => fixed(eye(D, N, armed)) + floor @ R :- dir(Dn), orth(Dn), orth(D), N > 0, fast(R).
fixed(wire(D, on)) + fixed(wire(E, off)) => fixed(wire(D, off)) + fixed(wire(E, on)) @ R :- dir(D), orth(E), fast(R).
fixed(wire(D, on)) + floor => fixed(wire(D, off)) + fixed(bars) @ R :- dir(D), fast(R).
fixed(wire(D, on)) + fixed(bars) => fixed(wire(D, off)) + floor @ R :- dir(D), fast(R).

% --- clocks ---------------------------------------------------------------------

clock(me(k(_, _, _, speed), _, _, _, _, none), 1000, M) :- pace(P), M is 0.5 / P.   % speed: twice the pace
clock(me(k(_, _, _, B), _, _, _, _, none), 1000, M) :- buffed(B), B \== speed, pace(P), M is 1 / P.
clock(me(_, _, _, _, _, D), 1000, M) :- orth(D), pipe_pace(P), M is 1 / P.   % (shoved: on the pipe clock)
clock(pp(_, _, _, _, _, _), 1000, M) :- pipe_pace(P), M is 1 / P.
clock(m(_), 1000, M) :- flame_pace(P), M is 1 / P.
clock(fixed(fire(_)), 10, M) :- burn_time(M).
clock(hd(_, _, _, _, _, _), 1000, T) :- snake_pace(P), T is 1 / P.
clock(lh(_, go, _, _, _), 1000, T) :- snake_pace(P), T is 1 / P.
clock(sn(null, _, _, _, _, _, _), 1000, T) :- snake_pace(P), T is 1 / P.   % the tail
clock(fixed(doom(_)), 10, T) :- doom_phase(T).
clock(ph(_, _, _, _, _), 1000, M) :- pipe_pace(P), M is 1 / P.

% --- drawing --------------------------------------------------------------------

door_hue(copper, '#c8763a'). door_hue(brass, '#d8b84a'). door_hue(iron, '#8a9098').
item_icon(copper_key, 'lorc/key', '#c8763a'). item_icon(brass_key, 'lorc/key', '#d8b84a'). item_icon(iron_key, 'lorc/key', '#8a9098').
item_icon(bomb, 'lorc/unlit-bomb', '#808890'). item_icon(poison_quiver, 'delapouite/quiver', '#9ad04a').
item_icon(health, 'lorc/heart-bottle', '#e5534b').
item_icon(unknown, 'lorc/standing-potion', '#c8b060').
item_icon(food, 'delapouite/hot-meal', '#e5a04d').
item_icon(pickaxe, 'lorc/mining', '#d9a066').
item_icon(sword, 'lorc/broadsword', '#d0d8e0').
item_icon(stick, 'delapouite/wood-stick', '#a07040').
item_icon(torch, 'delapouite/torch', '#ffb050').
item_icon(shield, 'lorc/checked-shield', '#a0b0c8').
item_icon(water, 'delapouite/full-wood-bucket', '#5fb4f0').
item_icon(bucket, 'delapouite/empty-wood-bucket', '#b08a5a').
item_icon(bow, 'lorc/pocket-bow', '#d9b26a').
item_icon(quiver, 'delapouite/quiver', '#b0773f').
item_icon(dagger, 'lorc/plain-dagger', '#d0d8e0').
item_icon(wand, 'lorc/fairy-wand', '#c0a0ff').
item_icon(lockpick, 'delapouite/lockpicks', '#c0c8d0').
item_icon(coil, 'delapouite/rope-coil', '#d0aa6a').
heavy_icon(barrel, 'delapouite/barrel', '#b0773f').
heavy_icon(crate, 'delapouite/wooden-crate', '#a0703a').
heavy_icon(block, 'lorc/stone-block', '#a8a39a').
heavy_icon(pulley, 'delapouite/pulley-hook', '#b8c0c8').
heavy_icon(herb, 'delapouite/herbs-bundle', '#7ac060').
heavy_icon(scroll, 'lorc/scroll-unfurled', '#e0c060').
heavy_icon(coins, 'delapouite/two-coins', '#f0d040').
heavy_icon(jewel, 'lorc/emerald', '#50e0a0').
heavy_icon(A, Ic, H) :- potion_cell(P, A), potion_icon(P, Ic, H).
potion_icon(strength, 'lorc/potion-ball', '#b77be0').
potion_icon(fireres, 'lorc/bubbling-flask', '#ff8a3d').
potion_icon(invis, 'lorc/fizzing-flask', '#90a0b0').
potion_icon(speed, 'lorc/corked-tube', '#f0f070').
potion_icon(health, 'lorc/heart-bottle', '#e5534b').
potion_icon(unknown, 'lorc/standing-potion', '#c8b060').
food_icon(apple, 'lorc/shiny-apple', '#e05a40').
food_icon(bread, 'delapouite/bread', '#d0a060').
food_icon(feast, 'delapouite/hot-meal', '#e5a04d').
class_hue(fighter, '#ff8a6a'). class_hue(ranger, '#7ad07a'). class_hue(thief, '#a0a8b8'). class_hue(magic, '#9a8aff').
fixture_icon(tree, 'lorc/oak', '#3f8a3a').
fixture_icon(bush, 'lorc/sprout', '#6ab04c').
fixture_icon(K, Ic, H) :- heavy_icon(K, Ic, H).
fixture_icon(wood, 'delapouite/packed-planks', '#b0773f').
fixture_icon(bag, 'lorc/knapsack', '#b08850').

color(fixed(wall), '#4a4440'). color(fixed(rock), '#2e2a26').
color(fixed(wire(_, off)), '#4a4440'). color(fixed(wire(_, on)), '#8a6d2a').
color(fixed(eye(_, _, _)), '#4a4440'). color(fixed(bars), '#3a3530').
color(fixed(door(K, _)), H) :- door_hue(K, H).
color(fixed(guild(C, _)), H) :- class_hue(C, H).
color(fixed(wood), '#4d3420'). color(fixed(fire(_)), '#5a2a10').
color(fixed(drain), '#4a4440'). color(puddle(_), '#1d3448').
color(fixed(window), '#4a4440').
color(ground(paved), '#3a3632'). color(ground(grass), '#1d3a1c'). color(ground(mud), '#3a2a18').
color(pipe(_), '#1d2a33'). color(pp(_, _, _, _, _, _), '#1d2a33'). color(ph(_, _, _, _, _), '#1d2a33').
color(fixed(dead), '#4a1010').
color(fixed(dw(_, _)), '#2a2622').
% a doomed cell flickers bright red and near black, phase by phase
color(fixed(doom(N)), '#ff2a1a') :- N mod 2 =:= 0.
color(fixed(doom(_)), '#140404').
color(fixed(burst), '#ff6a3a').
color(sn(_, _, _, _, _, _, _), '#24502a'). color(hd(_, _, _, _, _, _), '#24502a'). color(lh(_, _, _, _, _), '#24502a').
% a runner's cell is tinted by its class (near black when it is invisible)
color(me(k(_, _, _, invis), _, _, _, _, _), '#0a0c0e').
color(me(k(C, _, _, B), _, _, _, _, _), H) :- class(C), buffed(B), B \== invis, class_hue(C, H0), dim(H0, H).
dim('#ff8a6a', '#40231b'). dim('#7ad07a', '#1f341f'). dim('#a0a8b8', '#282a2e'). dim('#9a8aff', '#262340').
color(_, '#17140f').

pipe_hue('#7fa8c4').
square(DX, DY, [color(C), scale(0.36), at(DX, DY)]) :- pipe_hue(C).
pipe_squares(h, [-0.32-0, 0-0, 0.32-0]).
pipe_squares(v, [0-(-0.32), 0-0, 0-0.32]).
pipe_squares(j, [-0.32-0, 0.32-0, 0-(-0.32), 0-0.32, 0-0]).
pipe_icon(S, Opts) :- pipe_squares(S, L), member(DX-DY, L), square(DX, DY, Opts).
% a small arrowhead at the edge a mover faces (the art points down and right,
% 135 degrees clockwise from up: turn/1 turns it back)
pointer(D, C, 'lorc/arrowhead', [color(C), scale(0.25), at(X, Y), face(D), turn(-135)]) :- edge(D, X, Y).
edge(0, 0.4, 0). edge(2, 0, 0.4). edge(4, -0.4, 0). edge(6, 0, -0.4).
edge(1, 0.3, 0.3). edge(3, -0.3, 0.3). edge(5, -0.3, -0.3). edge(7, 0.3, -0.3).

icon(fixed(wall), 'delapouite/brick-wall', [color('#7d756c')]).
icon(fixed(rock), 'delapouite/brick-wall', [color('#4e4842')]).
icon(fixed(wire(_, _)), 'delapouite/brick-wall', [color('#7d756c')]).
icon(fixed(wire(D, on)), 'lorc/lightning-arc', [color('#f2d36b'), scale(0.6), face(D)]).
icon(fixed(eye(_, _, _)), 'lorc/eyeball', [color('#e8e0c8')]).
icon(fixed(bars), 'delapouite/closed-doors', [color('#9a8f80')]).
icon(fixed(gem), 'lorc/cut-diamond', [color('#7fd4ff')]).
icon(fixed(spikes), 'lorc/barbed-wire', [color('#c0c0c0')]).
icon(fixed(K), Ic, [color(H)]) :- fixture_icon(K, Ic, H).
icon(fixed(fire(K)), Ic, [color(H)]) :- fixture_icon(K, Ic, H).
icon(fixed(fire(_)), 'lorc/small-fire', [color('#ff8a3d'), scale(0.8)]).
icon(fixed(drain), 'delapouite/brick-wall', [color('#7d756c')]).
icon(fixed(drain), 'delapouite/hole', [color('#5fb4f0'), scale(0.6)]).
icon(ground(paved), 'delapouite/stone-path', [color('#5a544c'), scale(0.9)]).
icon(ground(grass), 'delapouite/grass', [color('#3f7a34'), scale(0.7)]).
icon(puddle(_), 'lorc/droplet-splash', [color('#5fb4f0'), scale(0.7)]).
icon(fixed(imp(K, _)), Ic, [color(H)]) :- heavy_icon(K, Ic, H).
icon(fixed(door(_, locked)), 'delapouite/locked-door', [color('#1a1714')]).
icon(fixed(door(_, unlocked)), 'delapouite/door', [color('#1a1714')]).
icon(fixed(door(_, back(D))), 'delapouite/door', [color('#1a1714'), scale(0.7)]) :- orth(D).
icon(fixed(guild(_, _)), 'delapouite/castle', [color('#e8e0c8')]).
icon(fixed(guild(_, Cr)), 'delapouite/plain-circle', [color('#f0d040'), scale(0.1), at(X, -0.44)]) :- credit_cap(M), between(1, M, K), K =< Cr, X is -0.42 + 0.12 * (K - 1).
icon(fixed(obj(O)), Ic, [color(H)]) :- item_icon(O, Ic, H).
icon(fixed(food(K)), Ic, [color(H)]) :- food_icon(K, Ic, H).
icon(fly(O, _, _), Ic, [color(H), scale(0.6)]) :- item_icon(O, Ic, H).
icon(pipe(S), 'delapouite/plain-square', Opts) :- pipe_icon(S, Opts).
icon(pp(S, _, _, _, _, _), 'delapouite/plain-square', Opts) :- rider_shape(S, J), pipe_icon(J, Opts).
rider_shape(h, h). rider_shape(v, v). rider_shape(j, j). rider_shape(jl, j). rider_shape(jb, j).
icon(pp(_, k(Cl, _, _, _), _, _, _, _), Ic, [color('#7fe0ff'), scale(0.7)]) :- class_icon(Cl, Ic).
icon(pp(_, _, _, _, _, D), Ic, Opts) :- pointer(D, '#7fe0ff', Ic, Opts).
icon(m(_), 'lorc/fire-bowl', [color('#ff8a3d')]).
icon(m(D), Ic, Opts) :- pointer(D, '#ffd27f', Ic, Opts).
% the runner: a figure for its class (a fighter's helm, a ranger's bow, a
% thief with a sack, a magic user's hat) colored by its level, its hit
% points as pips along the top, a pointer the way it faces, a white one
% toward its impulse while shoved, and a mark for the faction that is not
% the player's. Its class tints its cell (color/2) too, and its buff is its
% glow (light/4). (The compiler works out a character's keys from one
% state for each combination of the fields its icons read: class, hit
% points, facing, impulse, level and faction make 5,120, where the rest of
% the kit would make that hundreds of times as many, so the objects held
% are not drawn on the runner.)
level_hue(1, '#7fe0ff'). level_hue(2, '#a0f0a0'). level_hue(3, '#ffd27f'). level_hue(4, '#ff9adf').
class_icon(fighter, 'lorc/visored-helm'). class_icon(ranger, 'delapouite/archer').
class_icon(thief, 'delapouite/robber'). class_icon(magic, 'lorc/pointy-hat').
icon(me(k(Cl, _, _, _), _, _, L, _, _), Ic, [color(C)]) :- class_icon(Cl, Ic), level_hue(L, C).
icon(me(_, _, F, L, _, _), Ic, Opts) :- level_hue(L, C), pointer(F, C, Ic, Opts).
icon(me(_, _, _, _, _, D), 'lorc/arrowhead', [color('#ffffff'), scale(0.25), at(X, Y), face(D), turn(-135)]) :- orth(D), edge(D, X0, Y0), X is X0 * 0.5, Y is Y0 * 0.5.
icon(me(_, _, _, _, 1, _), 'delapouite/plain-circle', [color('#ff4040'), scale(0.18), at(0.32, 0.32)]).
icon(me(_, H, _, _, _, _), 'delapouite/plain-circle', [color('#e5534b'), scale(0.1), at(X, -0.44)]) :- between(1, H, K), X is -0.42 + 0.12 * (K - 1).
tie_hue(loose, '#d0aa6a'). tie_hue(taut, '#ff7a4a').
icon(fixed(dead), 'lorc/dread-skull', [color('#ff8080')]).
% the snake's head points down in its art: turn/1 turns it to face up
head_hue(go, '#b8f07a'). head_hue(stall, '#e0d070'). head_hue(veer(_), '#b8f07a').
lone_hue(go, '#8ff0c0'). lone_hue(fumble, '#c0a0ff').
icon(hd(I, M, _, _, _, _), 'delapouite/snake-tongue', [color(H), face(F), turn(180)]) :- facing(I, F), head_hue(M, H).
icon(lh(F, M, _, _, _), 'delapouite/snake-tongue', [color(H), face(F), turn(180)]) :- lone_hue(M, H).
icon(hd(_, _, _, O, _, _), Ic, [color(H), scale(0.35), at(0.3, 0.3)]) :- item_icon(O, Ic, H).
icon(lh(_, _, _, O, _), Ic, [color(H), scale(0.35), at(0.3, 0.3)]) :- item_icon(O, Ic, H).
% a drop on a wet head
icon(hd(_, _, _, _, wet, _), 'lorc/drop', [color('#5fb4f0'), scale(0.3), at(-0.3, 0.3)]).
% a segment: the tail small, one holding a unit larger and paler; a drop
% on a wet one
segment_look(null, _, _, '#8fd16a', 0.35).
segment_look(D, 0, body, '#8fd16a', 0.5) :- direction(D).
segment_look(D, 1, body, '#c8f08a', 0.7) :- direction(D).
segment_look(D, 0, neck, '#b8f090', 0.5) :- direction(D).   % the neck a little brighter
segment_look(D, 1, neck, '#e0ffb0', 0.7) :- direction(D).
icon(sn(I, _, L, _, _, N, _), 'delapouite/plain-circle', [color(C), scale(Sc)]) :- segment_look(I, L, N, C, Sc).
icon(sn(_, _, _, wet, _, _, _), 'lorc/drop', [color('#5fb4f0'), scale(0.3)]).
icon(sn(_, _, _, burning, _, _, _), 'lorc/small-fire', [color('#ff8a3d'), scale(0.6)]).
icon(fixed(burst), 'lorc/explosion-rays', [color('#ffd27f'), scale(0.8)]).
icon(fixed(frag), 'delapouite/plain-square', [color('#ff5a3a'), scale(0.25)]).
bond_style(b, [color('#8fd16a'), width(0.3), radius(0.3)]).
% rope: a thin line through its units, each a knot (red when taut); a
% sheave is its pulley
bond_style(r, [color('#d0aa6a'), width(0.14), radius(0.2)]).
icon(rope(K, _, _, T), 'delapouite/plain-circle', [color(C), scale(Sc)]) :- frail(K), tie_hue(T, C), rope_size(K, Sc).
rope_size(line, 0.24). rope_size(end, 0.34).
icon(rope(sheave, _, _, _), 'delapouite/pulley-hook', [color('#b8c0c8')]).
icon(rope(sheave, _, _, T), 'delapouite/plain-circle', [color(C), scale(0.2)]) :- tie_hue(T, C).
icon(ph(S, _, _, _, _), 'delapouite/plain-square', Opts) :- pipe_icon(S, Opts).
icon(ph(_, _, _, _, D), 'delapouite/snake-tongue', [color('#8ff0c0'), scale(0.7), face(D), turn(180)]).
icon(fixed(lamp), 'lorc/lantern-flame', [color('#ffd27f')]).
icon(fixed(window), 'delapouite/brick-wall', [color('#7d756c')]).
icon(fixed(window), 'delapouite/window', [color('#bcd8f0'), scale(0.75)]).
% a bag: the object on top drawn small, and a pip for each object it holds
icon(bag(_, _, _, _, _, _, _), 'lorc/knapsack', [color('#b08850')]).
icon(bag(S1, _, _, _, _, _, _), Ic, [color(H), scale(0.4), at(0.28, 0.28)]) :- item_icon(S1, Ic, H).
icon(bag(S1, S2, S3, S4, S5, S6, _), 'delapouite/plain-circle', [color('#f0e0c0'), scale(0.1), at(X, -0.44)]) :- bag_count(S1, S2, S3, S4, S5, S6, N), between(1, N, K), X is -0.3 + 0.12 * (K - 1).
gas_icon(steam, 'delapouite/steam', '#c8d8e0').
gas_icon(poison(dense), 'lorc/poison-gas', '#6a9a2a').
gas_icon(poison(light), 'lorc/poison-gas', '#b8e070').
gas_icon(fumes, 'lorc/fluffy-cloud', '#c09060').
gas_icon(plasma, 'lorc/fire-zone', '#ffb040').
gas_icon(venom, 'lorc/poison-gas', '#e0f070').
gas_icon(wind(_), 'lorc/wind-slap', '#c8e0f0').
icon(gas(wind(D), _), Ic, Opts) :- pointer(D, '#e8f4ff', Ic, Opts).
icon(gas(K, _), Ic, [color(H), scale(0.8)]) :- gas_icon(K, Ic, H).
icon(fixed(vent(_)), 'delapouite/brick-wall', [color('#7d756c')]).
icon(fixed(vent(K)), 'lorc/vortex', [color(H), scale(0.6)]) :- gas_icon(K, _, H).
% a directed wall: stone, with a small arrowhead at the edge its normal
% points through; an orthogonal piece a brick wall, an outer diagonal piece
% a round buttress, an inner diagonal piece a pointed one (a square turned
% to stand on its corner)
icon(fixed(dw(_, N)), 'delapouite/brick-wall', [color('#8a8070')]) :- orth(N).
icon(fixed(dw(outer, N)), 'delapouite/plain-circle', [color('#8a8070'), scale(0.95)]) :- diagonal(N).
icon(fixed(dw(inner, N)), 'delapouite/plain-square', [color('#8a8070'), scale(0.68), turn(45)]) :- diagonal(N).
icon(fixed(dw(_, N)), Ic, Opts) :- pointer(N, '#e8dcc0', Ic, Opts).
% a projectile: a ball, pointing the way it goes; a line follower on a
% slope is green
pj_hue(ray, _, '#ffe08a').
pj_hue(dart, _, '#9ad04a').
pj_hue(bres, 0, '#ffe08a').
pj_hue(bres, T, '#8fe3a0') :- T > 0.
icon(pj(K, M, _, T, _), 'delapouite/plain-circle', [color(C), scale(0.3)]) :- M == go, pj_hue(K, T, C).
icon(pj(_, M, _, _, _), 'delapouite/plain-circle', [color('#ff8a5c'), scale(0.3)]) :- M \== go.
icon(pj(_, _, A, _, _), Ic, Opts) :- pointer(A, '#ffe08a', Ic, Opts).

% --- light ----------------------------------------------------------------------
%
% The board is dim (ambient_light/1) and some things glow (light/3, light/4;
% the first clause that matches a state gives its light). A lamp gives a
% steady warm light with a slight flicker; fire and flames a bright red one
% that flickers hard; a burning snake segment glows like fire; a torch,
% lying or held, a warm flickering one. Snake segments glow pale blue a
% cell around, and a snake's head bluish white two cells around (one when
% the snake is short, see "snake senses"). A runner's buff is a glow of
% its color a cell around. Walls and rock glow a very faint green.
%
% Daylight comes from what is open to the sky: windows, set in the outer
% walls, and the ground outdoors. Paving and grass count as outdoors, and
% so do puddles on them; bare earth (floor) and mud do not, since mud is
% what a puddle leaves on bare earth, by the drain or anywhere indoors.
% (Grass can still grow indoors where such mud dries, and that grass
% gives daylight too.) Their brightness follows the daylight time basis,
% and their light goes in straight lines like any other, so a room is lit
% by day only through its windows and openings; the ambient level, the
% same by day and by night, keeps nights dim but not black.
ambient_light(0.25).
light(fixed(lamp), 3, '#ffd890', flicker(0.06, 0.6)).
light(fixed(window), 5, '#a8a290', daylight).
light(ground(T), 2, '#6e685c', daylight) :- open_sky(T).
light(puddle(T), 2, '#6e685c', daylight) :- open_sky(T).
open_sky(paved). open_sky(grass).
light(fixed(fire(_)), 3, '#ff4a20', flicker(0.45, 0.15)).
light(m(_), 3, '#ff5a20', flicker(0.45, 0.15)).
light(fixed(obj(torch)), 2, '#ffb060', flicker(0.3, 0.2)).
light(me(k(_, torch, _, _), _, _, _, _, _), 2, '#ffb060', flicker(0.3, 0.2)).
light(me(k(_, _, _, S), _, _, _, _, _), 1, H) :- buff(S), status_hue(S, H).
light(me(k(_, _, S, _), _, _, _, _, _), 1, H) :- debuff(S), status_hue(S, H).
status_hue(strength, '#c8a0ff'). status_hue(fireres, '#ffb070'). status_hue(berserk, '#ff5050').
status_hue(invis, '#202830'). status_hue(poisoned, '#9ad04a'). status_hue(speed, '#f0f070'). status_hue(burning, '#ff6a2a').
light(gas(plasma, _), 2, '#ff9a30', flicker(0.6, 0.08)).
light(sn(_, _, _, burning, _, _, _), 2, '#ff5a20', flicker(0.45, 0.15)).
light(sn(_, _, _, _, _, neck, _), 1, '#6a8aba').
light(sn(_, _, _, _, _, _, _), 1, '#4a6a9a').
light(hd(_, _, S, _, _, _), 1, '#b8d0ff') :- short(S).   % (a short snake's head: one cell)
light(hd(_, _, _, _, _, _), 2, '#b8d0ff').
light(lh(_, _, _, _, _), 2, '#b8d0ff').
light(ph(_, _, _, _, _), 2, '#b8d0ff').
light(fixed(wall), 1, '#0a240e').
light(fixed(rock), 1, '#0a240e').

% Light travels in straight lines and is stopped or dimmed by what it
% passes (transmits/2, the share of light a cell lets through; any state
% not listed is clear): walls, rock and everything set in them block it,
% except windows, which pass most of it; bars, doors, crates, barrels,
% stone blocks, trees and the guilds dim it;
% floor, ground, puddles, gases, objects, runners and snakes are clear. A
% burning fixture passes what the fixture would.
transmits(fixed(K), F) :- shade(K, F).
shade(wall, 0). shade(rock, 0). shade(wire(_, _), 0). shade(eye(_, _, _), 0).
shade(drain, 0). shade(vent(_), 0). shade(dw(_, _), 0). shade(wood, 0).
shade(lamp, 0). shade(window, 0.8).
shade(bars, 0.6). shade(door(_, _), 0.3). shade(guild(_, _), 0.4).
shade(crate, 0.4). shade(barrel, 0.5). shade(block, 0.2). shade(pulley, 0.7).
shade(tree, 0.5). shade(bush, 0.8).
shade(imp(K, _), F) :- heavy(K), shade(K, F).
shade(fire(K), F) :- shade(K, F).

% --- descriptions ---------------------------------------------------------------
%
% A line of text for each kind of cell (describe/2, describe/3), for the
% viewer's description of the cell a player points at. The first clause
% that holds gives it; describe/3 also takes the state of the asker's
% character (the viewer), so a magic user knows a potion that others know
% only by its color, a thief knows a lock-pick set, and a runner sees
% another as an ally or a rival. A variable of the pattern written into
% the text shows its value (named by called/2, else with underscores as
% spaces), filled in from the cell; what the body works out is computed
% for each class of the fields it reads. A cell with no clause reads as
% its functor.
called(magic, 'magic user'). called(none, '').
called(strength, strong). called(fireres, 'fire-resistant'). called(invis, invisible). called(speed, fast).
% things, with their articles
called(pickaxe, 'a pick-axe'). called(stick, 'a stick'). called(torch, 'a torch').
called(water, 'a full bucket'). called(bucket, 'an empty bucket'). called(coil, 'a coil of rope').
called(sword, 'a sword'). called(bow, 'a bow'). called(quiver, 'a quiver of darts').
called(poison_quiver, 'a quiver of poisoned darts'). called(dagger, 'a dagger'). called(wand, 'a wand').
called(bomb, 'a bomb'). called(shield, 'a shield'). called(copper_key, 'a copper key').
called(brass_key, 'a brass key'). called(iron_key, 'an iron key'). called(food, food).
called(lockpick, 'a lock-pick set'). called(health, 'a potion of healing'). called(unknown, 'an unidentified potion').
called(held_end_loose, 'a rope end'). called(held_end_taut, 'a taut rope end').
called(held_middle_loose, 'a rope'). called(held_middle_taut, 'a taut rope').
called(barrel, 'a barrel'). called(crate, 'a crate'). called(block, 'a stone block'). called(pulley, 'a pulley').
called(herb, 'a herb'). called(scroll, 'a scroll'). called(coins, coins). called(jewel, 'a jewel').
called(wood, 'a wooden wall'). called(tree, 'a tree'). called(bush, 'a bush'). called(snake, 'a snake segment').
called(rope, rope). called(bag, 'a bag').
called(apple, 'an apple'). called(bread, bread). called(feast, 'a feast').
called(strength_potion, 'a purple potion'). called(fireres_potion, 'an orange potion').
called(invis_potion, 'a gray potion'). called(speed_potion, 'a yellow potion').
called(health_potion, 'a potion of healing'). called(unknown_potion, 'an unidentified potion').

describe(floor, 'bare floor').
describe(ground(paved), paving).
describe(ground(grass), 'grass: slows you a little').
describe(ground(mud), 'mud: slows you; bushes sprout in it').
describe(puddle(_), 'a puddle: it puts out flames and fills an empty bucket').
% the walls and what is set in them
describe(fixed(wall), 'a wall: a pick-axe breaks it (u)').
describe(fixed(rock), 'rock: nothing breaks it').
describe(fixed(dw(_, _)), 'a castle wall: arrows glance off it').
describe(fixed(wood), 'a wooden wall: it burns').
describe(fixed(lamp), 'a lamp').
describe(fixed(window), 'a window: daylight comes in through it').
describe(fixed(drain), 'a drain: puddles come and go beside it').
describe(fixed(vent(K)), ['a vent puffing ', G]) :- gas_name(K, G).
describe(fixed(eye(_, _, _)), 'an eye: it shuts a gate when a runner stands beside it').
describe(fixed(wire(_, on)), 'a wire carrying a pulse').
describe(fixed(wire(_, off)), 'a wire from an eye to a gate').
describe(fixed(bars), 'bars: a shut gate').
% things in the way
describe(fixed(gem), 'a gem: walk into it to collect it').
describe(fixed(spikes), 'spikes: walking into them kills').
describe(fixed(dead), 'a skull').
describe(fixed(doom(_)), 'a dying snake segment').
describe(fixed(burst), 'a bursting snake segment').
describe(fixed(frag), 'a fragment of snake').
describe(fixed(crate), 'a crate: too heavy to push unless you are strong (a potion of strength, or berserker rage); it burns').
describe(fixed(barrel), 'a barrel: heavy; only a strong runner pushes it; it burns').
describe(fixed(block), 'a stone block: heavy; only a strong runner pushes it').
describe(fixed(pulley), 'a pulley: heavy; rope runs through it').
describe(fixed(imp(K, _)), [K, ', sliding']).
describe(fixed(tree), 'a tree: a blade cuts it into a stick').
describe(fixed(bush), 'a bush: a blade cuts it into a herb').
describe(fixed(herb), 'a herb: a magic user brews it into a potion with a full bucket').
describe(fixed(scroll), 'a scroll: a magic user reads it (q)').
describe(fixed(coins), 'coins: push them into a guild for credit').
describe(fixed(jewel), 'a jewel: push it into a guild for credit').
describe(fixed(fire(K)), [K, ', burning']).
describe(fixed(food(K)), [K, ': food; take it into your off hand and eat it (u)']).
describe(fixed(guild(C, Cr)), ['the ', C, ' guild, holding ', Cr, ' credit: a ', C, ' walking in with credit enough goes up a level']).
% doors
describe(fixed(door(K, locked)), ['a locked ', K, ' door: its key or a lock-pick set opens it']).
describe(fixed(door(K, unlocked)), ['an unlocked ', K, ' door: walk through it; u with an empty hand locks it']).
describe(fixed(door(K, back(_))), ['an open ', K, ' door']).
% potions: a magic user knows every potion; everyone knows healing, and
% the rest by color
describe(fixed(health_potion), 'a potion of healing: drink it with q, facing it').
describe(fixed(unknown_potion), 'an unidentified potion: drink it with q, facing it').
describe(fixed(strength_potion), me(k(magic, _, _, _), _, _, _, _, _), 'a potion of strength: drink it with q, facing it').
describe(fixed(fireres_potion), me(k(magic, _, _, _), _, _, _, _, _), 'a potion of fire resistance: drink it with q, facing it').
describe(fixed(invis_potion), me(k(magic, _, _, _), _, _, _, _, _), 'a potion of invisibility: drink it with q, facing it').
describe(fixed(speed_potion), me(k(magic, _, _, _), _, _, _, _, _), 'a potion of speed: drink it with q, facing it').
describe(fixed(strength_potion), 'a purple potion: drink it with q, facing it').
describe(fixed(fireres_potion), 'an orange potion: drink it with q, facing it').
describe(fixed(invis_potion), 'a gray potion: drink it with q, facing it').
describe(fixed(speed_potion), 'a yellow potion: drink it with q, facing it').
% objects lying on the floor: what each is for, and whose it is
describe(fixed(obj(lockpick)), me(k(thief, _, _, _), _, _, _, _, _), 'a lock-pick set: it opens locked doors, most times').
describe(fixed(obj(lockpick)), 'a set of fine tools, a thief''s').
describe(fixed(obj(O)), me(k(C, _, _, _), _, _, _, _, _), [O, ': a ', Owner, '''s, no use to a ', C]) :- class_object(O), \+ belongs(O, C), belongs(O, Owner).
describe(fixed(obj(O)), [O, ': ', Use]) :- object_use(O, Use).
describe(fly(O, _, _), [O, ', thrown']).
object_use(pickaxe, 'it breaks a wall or turns a pipe in front (u), and cuts').
object_use(stick, 'light it at a fire to make a torch').
object_use(torch, 'it lights what burns (u)').
object_use(water, 'it puts out a flame or a fire (u)').
object_use(bucket, 'fill it at a puddle or a drain (u)').
object_use(coil, 'lay it out as rope').
object_use(sword, 'a fighter''s blade').
object_use(bow, 'a fighter fires it (f); a ranger takes it as a quiver').
object_use(quiver, 'a ranger fires it (f)').
object_use(poison_quiver, 'a ranger fires it (f)').
object_use(dagger, 'a thief''s or magic user''s blade').
object_use(wand, 'a magic user fires it (f)').
object_use(bomb, 'a torch or a fire sets it off').
object_use(shield, 'it wards off blows').
object_use(copper_key, 'it opens copper doors').
object_use(brass_key, 'it opens brass doors').
object_use(iron_key, 'it opens iron doors').
object_use(lockpick, 'a thief opens locked doors with it').
% pipes: a straight segment is entered along it; crosswise it blocks a
% runner and bounces a rider back
describe(pipe(h), 'a pipe running east-west: enter it from the east or west; crosswise it blocks you and bounces riders back; a pick-axe turns it (u)').
describe(pipe(v), 'a pipe running north-south: enter it from the north or south; crosswise it blocks you and bounces riders back; a pick-axe turns it (u)').
describe(pipe(j), 'a pipe junction: enter it from any side; a rider turns left if it can, else right, else goes on').
% runners: an ally or a rival of the asker, with class, level, hit points,
% what it holds and its buff
describe(me(k(C, D, N, B), H, _, L, Fa, _), me(_, _, _, _, Fv, _),
         [Side, ' ', C, ', level ', L, ', ', H, ' hit points', and(', holding ', [D, Held], ', empty-handed'), and(', ', [B, Debuff], '')]) :-
    side(Fa, Fv, Side), off_hand(N, Held, Debuff).
describe(me(k(C, D, N, B), H, _, L, Fa, _),
         ['a ', C, ' of faction ', Fa, ', level ', L, ', ', H, ' hit points', and(', holding ', [D, Held], ', empty-handed'), and(', ', [B, Debuff], '')]) :-
    off_hand(N, Held, Debuff).
describe(pp(_, k(C, D, N, _), H, L, _, Dr), ['a ', C, ', level ', L, ', ', H, ' hit points', and(', holding ', [D, N], ''), ', riding the pipe ', W]) :-
    dir_word(Dr, W).
side(F, F, 'an allied').
side(F, G, 'a rival') :- faction(F), faction(G), F \== G.
% the off hand holds an object, or a debuff (a status, not a thing held)
off_hand(N, none, N) :- debuff(N).
off_hand(N, N, none) :- \+ debuff(N).
dir_word(0, east). dir_word(1, 'south-east'). dir_word(2, south). dir_word(3, 'south-west').
dir_word(4, west). dir_word(5, 'north-west'). dir_word(6, north). dir_word(7, 'north-east').
% a flame, gases, projectiles
describe(m(D), ['a flame heading ', W, ': it burns you, and turns left at walls']) :- dir_word(D, W).
describe(gas(K, _), G) :- gas_name(K, G).
gas_name(steam, steam). gas_name(poison(dense), 'dense poison gas'). gas_name(poison(light), 'thin poison gas').
gas_name(fumes, 'flammable fumes'). gas_name(plasma, 'burning gas'). gas_name(venom, 'snake venom: poison, and it burns').
gas_name(wind(D), ['wind blowing ', W]) :- dir_word(D, W).
describe(pj(ray, _, _, _, _), 'an arrow in flight').
describe(pj(dart, _, _, _, _), 'a poisoned dart in flight').
describe(pj(bres, _, _, _, _), 'a bolt in flight').
% the snake, rope and bags
describe(hd(_, _, _, O, _, _), ['a snake''s head', and(', holding ', [O], '')]).
describe(lh(_, _, _, O, _), ['a snake, all head', and(', holding ', [O], '')]).
describe(ph(_, _, _, O, D), ['a snake riding the pipe ', W, and(', holding ', [O], '')]) :- dir_word(D, W).
describe(sn(_, _, _, W, _, N, _), ['a ', W, ' ', N, ' segment of a snake']).
describe(rope(sheave, _, _, T), ['a pulley with ', T, ' rope through it']).
describe(rope(_, _, _, T), [T, ' rope']).
describe(bag(S1, S2, S3, S4, S5, S6, _), ['a bag', and(' holding ', [S1, S2, S3, S4, S5, S6], ', empty'), ': d, o and g take from it and put into it']).

% --- game layer -----------------------------------------------------------------

% a runner of each class (the player is faction 0), and the snake
character(runner, me(k(thief, none, none, none), H, 6, 1, 0, none)) :- max_hp(H).
character(fighter, me(k(fighter, none, none, none), H, 6, 1, 0, none)) :- max_hp(H).
character(ranger, me(k(ranger, none, none, none), H, 6, 1, 0, none)) :- max_hp(H).
character(magic_user, me(k(magic, none, none, none), H, 6, 1, 0, none)) :- max_hp(H).
character(snake, lh(0, go, S, none, earth)) :- start_length(S).
spawn(C, X, Y) :- member(C, [runner, fighter, ranger, magic_user]), rows(Rows), find_in_rows(Rows, '@', X, Y).
spawn(snake, X, Y) :- rows(Rows), find_in_rows(Rows, '&', X, Y).
view(me(_, _, _, _, _, _), 9). view(pp(_, _, _, _, _, _), 9).
view(hd(_, _, _, _, _, _), 9). view(lh(_, _, _, _, _), 9). view(ph(_, _, _, _, _), 9).

% painting (docs/viewer.md, "Painting tools"): the palette holds the level's
% fixtures, floor, ground, liquids, gases and objects, but no character, snake,
% rider or flame, which cost their rate bound for as long as they stay on
% the board (spec/rate-budget.md: a second of spraying runners slowed the
% game ninefold); characters come from spawn/3. A terminal playing a
% runner gets none of the palette's tools, only tap to go (below).
palette(floor). palette(fixed(wall)). palette(fixed(rock)). palette(fixed(gem)).
palette(fixed(spikes)). palette(fixed(wood)). palette(fixed(crate)). palette(fixed(barrel)).
palette(fixed(block)). palette(fixed(pulley)). palette(fixed(lamp)). palette(fixed(drain)).
palette(fixed(tree)). palette(fixed(bush)). palette(fixed(herb)). palette(fixed(scroll)).
palette(fixed(coins)). palette(fixed(jewel)). palette(fixed(food(apple))).
palette(fixed(strength_potion)). palette(fixed(health_potion)). palette(fixed(unknown_potion)).
palette(fixed(obj(pickaxe))). palette(fixed(obj(stick))). palette(fixed(obj(water))).
palette(fixed(obj(bucket))). palette(fixed(obj(coil))). palette(fixed(obj(shield))).
palette(fixed(obj(copper_key))). palette(fixed(door(copper, locked))).
palette(pipe(h)). palette(pipe(v)). palette(pipe(j)).
palette(puddle(earth)). palette(ground(paved)). palette(ground(grass)). palette(ground(mud)).
palette(gas(steam, earth)). palette(gas(fumes, earth)). palette(gas(poison(light), earth)).
% tap to go (models/lib/goto.pl): a runner on foot taps a cell and walks
% there by its arrows, along a shortest route through empty space and what
% diffuses aside: floor, ground, puddles and the thin gases (not plasma,
% poison or venom). Pipes are not on any route, nor is anything pushed: a
% crate, a bag or a potion in the way is gone round.
tool_for(me(_, _, _, _, _, _), goto).
walkable([floor, ground(_), puddle(_), gas(steam, earth), gas(fumes, earth), gas(wind(_), earth)]).
include('../lib/goto.pl').

meter(gems, stock(0, 0, 999)).
meter(left, count(fixed(gem))).
show(gems, number(2), 'GEMS', top_left).
show(left, number(2), 'LEFT', top_right).

happen(inf, world(won), 20) :- count_type(fixed(gem), 0), finish('Every gem collected').
happen(inf, terminal(lost), 20) :- self(T), removed(T), finish('You died').
% a hint for a runner who starts in the first room, once for each terminal
% (its memory keeps it through a restart)
happen(inf, terminal(hint), 0.5) :-
    self(T), \+ recall(hinted, yes), locate(T, X, Y), X < 8, Y < 9, read(X, Y, me(_, _, _, _, _, _)),
    store(hinted, yes),
    say('Collect every gem. To leave this room, push the crate east: it is too heavy unless you are strong, and a potion may help (q drinks the one you face). The pipe below runs east-west, so it lets you in from above only once a pick-axe turns it (u).').

% --- the level ------------------------------------------------------------------
%
% Start in the room at the top left as a thief. Take the pick-axe (g) and
% break into the gem pocket in the wall (u). Drink a strength potion in
% front of the crate (q; the second potion is there for when the strength
% wears off) and push the crate east out of the gap into the hall. Douse
% the flame with the bucket, or dodge it, and fetch the copper key (g):
% walking into the copper door with it unlocks the door, and walking on
% swaps the runner through, the door pushing it on and swinging shut
% behind. The vault's eye shuts the gate behind you when you take the gem
% under it. The vault's only other way out is the pipe in its floor, which
% runs down, turns west at its first junction, and turns left into the
% chamber below at the second, where the last gems are. Walk back into the
% pipe from the chamber: at the second junction it turns west, and at the
% third right, up through the spike pit; the top segment, under the start
% room, lies across the way and sends the rider back down (a straight
% segment across a rider's way bounces it), until the second pick-axe, by
% the bow, turns it from the room above. tests/test_pipeline.mjs plays
% this route through to the last gem. Since a new player took the pipe
% for the way out, a runner in the first room is told how to leave it
% (the hint timer above), and the pipe, the crate and the potions say the
% same when described.
%
% The rest is there to play with and lies off that route: a bow (a
% fighter's), a quiver (a ranger's), a torch, a stone block and an empty
% bag in the start room, and a runner of the other faction, a fighter
% with a sword, in its south-west corner (facing the wall, so that it
% attacks only once it is turned; a blow turns it to face its attacker
% most of the time); a lamp in the wall between the start room and the
% hall, castle walls along the hall's east side (and its inner corner), a
% puddle on its floor, which puts the flame out if it walks in, a bomb
% beside the puddle, and a vent of fumes in its south wall, which the
% flame may set off; an empty bucket, a barrel, a drain, a potion of
% healing, a stick, coins, a jewel and the thieves' guild in the vault;
% food, a scroll, a lamp and a bag holding a stick and food in the
% chamber; a pulley and a coil of rope at the foot of the hall, and a
% sword at its head. Daylight comes in through windows in the start
% room's north and west walls and the vault's east wall, and from the
% paving at the hall's head and the grass by its puddle, which are open
% to the sky.

include('../lib/rows.pl').   % draw_rows/1, find_in_rows/4
world_size(24, 19).
begin :- rows(Rows), draw_rows(Rows).

rows(['RRR^RRRRRRRRRRRRRRRRRRRR',
      'R@   m W# t z:::##v<<<ER',
      'R     #*#   x    D    *R',
      'Ry  x  ##  *    [#  Y GR',
      '^ w     B   k   [#$  h ^',
      'Rq     p#       [# *% UR',
      'RN b xp L x  *  [#u   LR',
      'RSa  {  #   M"";[###|d#R',
      'R &   o #P c !~ [###|##R',
      'R###=######f####JRRR|##R',
      'Rxxx|xxxRRRRRRRRRRRR|RRR',
      'Rxxx|xxxRRRRRRRRRRRR|RRR',
      'Rxxx|xxxRRRRRRRRRRRR|RRR',
      'RRRR+=======+=======+RRR',
      'RRRRRRRRRRRR|RRRRRRRRRRR',
      'RRRRRRRRRRRR|RRRRRRRRRRR',
      'RRRRRRRRRRF  *nRRRRRRRRR',
      'RRRRRRRRRR}*? LRRRRRRRRR',
      'RRRRRRRRRRRRRRRRRRRRRRRR']).
legend('R', fixed(rock)).
legend('#', fixed(wall)).
legend(' ', floor).
legend('@', floor).                     % where the runner starts
legend('&', floor).                     % where the snake starts
legend('*', fixed(gem)).
legend(o, fixed(food(apple))).
legend('F', fixed(food(feast))).
legend(x, fixed(spikes)).
legend('B', fixed(crate)).
legend(p, fixed(strength_potion)).
legend(k, fixed(obj(copper_key))).
legend(w, fixed(obj(pickaxe))).        % a second pick-axe, to turn the pipe below
legend(a, fixed(obj(pickaxe))).
legend(b, fixed(obj(water))).
legend('D', fixed(door(copper, locked))).
legend('M', m(0)).
legend('=', pipe(h)).
legend('|', pipe(v)).
legend('+', pipe(j)).
legend('<', fixed(wire(4, off))).
legend(v, fixed(wire(2, off))).
legend('E', fixed(eye(4, 1, armed))).
legend('L', fixed(lamp)).
legend(d, fixed(drain)).
legend('~', puddle(earth)).
legend('W', fixed(wood)).
legend('U', fixed(barrel)).
legend('S', fixed(block)).
legend(y, fixed(obj(bow))).
legend(q, fixed(obj(quiver))).
legend(m, fixed(obj(torch))).
legend(u, fixed(obj(bucket))).
legend(h, fixed(health_potion)).
legend('[', fixed(dw(outer, 4))).        % castle walls facing west, into the hall
legend('J', fixed(dw(inner, 5))).        % and the hall's inner corner, facing north-west
legend(f, fixed(vent(fumes))).           % a vent puffing fumes into the hall, where the flame may set them off
legend(c, fixed(obj(coil))).             % a coil of rope, and a pulley to thread it through
legend('P', fixed(pulley)).
legend('!', fixed(obj(bomb))).            % a bomb by the hall's puddle
legend(z, fixed(obj(sword))).            % a sword in the hall and a stick in the vault
legend('Y', fixed(obj(stick))).
legend(':', ground(paved)).              % paving at the head of the hall, grass and mud by its puddle
legend('"', ground(grass)).
legend(';', ground(mud)).
legend(t, fixed(tree)).                  % a tree at the head of the hall, a bush in the chamber,
legend(n, fixed(bush)).
legend('^', fixed(window)).              % windows in the outer walls of the start room and the vault
legend('G', fixed(guild(thief, 0))).     % the thieves' guild, with treasure, in the vault
legend('$', fixed(coins)).
legend('%', fixed(jewel)).
legend('?', fixed(scroll)).
legend('N', me(k(fighter, sword, none, none), 8, 4, 1, 1, none)).   % a fighter of the other faction
legend('{', bag(none, none, none, none, none, none, none)).   % an empty bag in the start room, and one with a stick and food in the chamber
legend('}', bag(stick, food, none, none, none, none, none)).
