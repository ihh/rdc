% Pipeline: a port of the BBC Micro game to local reactions. Collect every
% gem in a maze of rooms and pipes. Walking into spikes or a fire kills
% you; flames wander the halls and burn you (see "hit points"). Two
% characters can play: the runner of the original, and a snake
% (spec/pipeline-snake.md).
%
% Everything below is a reaction between a cell and one neighbor. No rule
% reaches further than the two cells it rewrites, and nothing teleports:
% pipes do the transporting, wires carry the traps' signals, and the
% player's inventory travels in the player's own state.
%
% The board is the Moore world, 8 neighbors, directions clockwise from east
% (0 east, 2 south, 4 west, 6 north; the odd ones diagonal). Everything
% but the projectiles keeps to the four orthogonal directions, as in the
% original: headings and ports hold only those (orth/1), and a rule that
% names no direction of its own says dir(D), orth(D). The compiler keeps
% such a rule as one case for the four directions, and leaves the clauses
% that cannot fire on a diagonal out of the diagonal directions' analysis.
%
% --- the player ------------------------------------------------------------
%
% On foot the player is me(Inv, HP, Buff, Face, Tie). Inv is a list of
% inv_size/1 slots, each holding an object or none; HP its hit points and
% Buff its one buff or debuff (see "hit points"); Face is the direction the
% player last moved or tried to move; Tie is none, or loose or taut when
% the player is tied to a rope (see "rope"). The player runs on a clock of pace/1 beats a
% second and acts at most once a beat: the arrows step (or turn the player
% to face whatever blocks the way), g rotates the inventory with the cell in
% front, t throws the first object forward, u uses it, and f fires an
% arrow.
%
% g (get/drop) takes the cell in front and the slots as one list, the cell
% first, and rotates it by one: the object in front (none for bare floor)
% goes into the first slot, every slot moves down one, and the object in the
% last slot is put down in front. With one slot this swaps what you hold
% with what lies in front of you. With bare floor in front and an empty last
% slot it just rotates the inventory, which brings the next object to the
% first slot, ready to throw or use.
%
% The objects, object/1 below, are 25 kinds in 5-bit slots: keys of four
% colors; potions of strength, fire resistance, healing and an unknown
% potion, and food (used with u, see "hit points"); the pick-axe, sword,
% stick, torch and shield; full and empty buckets; a match and a flask of
% oil; a bow, a quiver and a fire quiver; a bomb; two magic scrolls (their
% effects are still to be decided: they can be carried and thrown); and a
% coil of rope. A pick-axe turns a straight pipe segment in front from
% horizontal to vertical or back (and is kept), and breaks the wall (or
% wooden wall) in front into floor (and is used up); the outer rock does
% not break. A sword cuts a stick from a wooden wall. A full bucket puts
% out the flame or fire in front and becomes an empty bucket; an empty
% bucket fills from a puddle or a drain. A match lights the flammable
% fixture in front, or starts a flame on bare floor; a torch lights a
% flammable fixture and is kept; either sets off a bomb, a burst of plasma.
% Oil poured on a stick makes a torch, on a quiver a fire quiver. A key is
% not used with u: a door opens when you walk into it holding its key (in
% any slot), and the key is used up. The pick-axe, sword and stick are
% weapons, and a shield worn in the last slot defends (see "combat").
%
% A runner holding a bow and a quiver (in any slots) fires an arrow with f:
% a projectile (see "projectiles") flies from the cell in front, straight
% the way the runner faces. One arrow in ten (quiver_wear/1) uses up the
% quiver. An arrow puts out a flame it flies into; against anything else
% it bounces or waits, and falls to the floor within a couple of seconds.
% A fire quiver shoots fire arrows, which also light the flammable fixture
% they fly into and set off bombs. The snake's mouth takes neither bow nor
% quiver (mouth/1).
%
% Some uses fail. odds/2 gives the chance a use works: a match fails 3 times
% in 10 and is used up all the same, a pick-axe 2 in 10 and a sword 1 in
% 10, both kept. The two outcomes are two reactions at the key's rate times
% each chance. A kept object that fails leaves the runner as it was, and
% the outcome restarts its clock (reset_clock(home)), so a failure costs
% the beat. (A fumbling state, fumble/4, did this before; it held about
% 170,000 states once slots took 5 bits.)
%
% A thrown object flies forward from the cell in front of you, up to
% throw_range/1 cells, and lands where it stops: at the end of its range or
% in front of the first obstacle. It is then used on the cell in front of
% it, in its direction of flight, when that cell is something it acts on,
% with the same odds: a bucket lands as what it became, a used-up object is
% gone, and a kept object that failed lies there. Otherwise it lies on the
% floor where it landed, to be picked up again.
%
% A runner with strength or berserker rage (see "hit points") pushes: the push gives the
% crate an impulse (as in pusher.pl); the crate moves if the cell beyond is
% floor; the runner stays put, and its next step takes it into the gap.
% Each push may wear the strength off, more likely for a heavier object
% (push_wear/2). There are three pushable objects of different
% masses: barrels (1), crates (2) and stone blocks (4). An impulse that
% meets another pushable object passes on to it with chance
% p = min(1, 2 m1 / (m1 + m2)) (1 - mu), as velocity passes from mass m1 to
% m2 in an elastic collision, less the floor's friction mu; with chance
% 1 - p it fizzles. A crate passes its impulse to a barrel 9 times in 10, a
% barrel to a stone block 9 times in 25.
%
% --- pipes -----------------------------------------------------------------
%
% Pipe segments are pipe(h) (horizontal), pipe(v) (vertical) and pipe(j)
% (a junction box). Walking into a straight segment along its axis, or into
% a junction from any side, puts the player into the pipe as
% pp(S, Inv, HP, D): segment S holding the player, carrying Inv and its
% hit points, heading D (S is h, v, j, or jl and jb for a junction in the
% traversal states left_tried and both_tried below). The player keeps its
% inventory and hit points but loses its buff or debuff,
% and runs on the faster pipe clock, pipe_pace/1, taking one cell a beat.
% T is entered, the only state in a straight segment, or left_tried or
% both_tried in a junction.
%   - entered, in a straight segment: the cell ahead must be a pipe segment
%     of any kind with no player in it, and the player moves there; floor
%     (or a gem or a puddle) ahead lets the player out, on foot; spikes, a
%     flame or a fire ahead kill; anything else reverses D (a bounce).
%   - entered, in a junction: the cell to the left (of D) must be the
%     straight segment aligned with the left direction, and the player
%     turns left into it; otherwise T becomes left_tried.
%   - left_tried: the same to the right; otherwise T becomes both_tried.
%   - both_tried: the cell ahead must be the straight segment aligned with
%     D, and the player goes on into it; otherwise D reverses and T stays
%     both_tried, so the next beat tries the way the player came.
% Each failed attempt is a change of state, which costs a beat of the
% clock, so a junction holds the player for one to three beats. A junction
% whose four neighbors all fail holds the player for good: a trap.
%
% A lone snake's head (see "the snake") rides the pipes the same way, as
% ph(S, T, Len, O, D), carrying its stored length Len and its object O, and
% leaves them as a lone head again.
%
% --- traps -----------------------------------------------------------------
%
% An eye, eye(D, N, Phase), sits in a wall and watches its neighbors. When
% a player on foot stands next to it the eye sends a pulse into the wire
% cell in direction D, at most N times; it fires again only after the cell
% it watches is bare floor again. A wire, wire(D, S), is a wall cell
% pointing at the next wire (D), carrying a pulse (on) or not (off). A
% pulse passes from each wire to the one it points at. The last wire points
% at a gate cell: a pulse arriving there turns bare floor into bars (the
% gate shuts) and bars into floor (it opens). A pulse waits while anything
% else (a player, say) stands in the gate. The wire is the chain of
% pointers from the eye to the gate, as a snake's body is (snake.pl), so the
% eye and the gate need not be near each other.
%
% --- flames, fire and water --------------------------------------------------
%
% A flame, m(D), runs on its own clock and follows the original's pattern:
% it moves forward while it can, and turns left when something blocks it.
% It kills a player it moves into, and goes out in a puddle.
%
% Wooden walls, crates and barrels burn. A flame or a burning cell next to
% one sets it alight, at a rate proportional to the number of burning
% neighbors, as fire(K) for a burning K; it burns for burn_time/1 seconds
% or so (its clock, gamma shape 10), lighting its neighbors, and burns out
% to floor, which opens a way through. A full bucket puts it out and leaves
% the fixture as it was. Dry snake segments catch too, but burn as live
% segments (see "the snake").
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
% it picks up a key or a tool with nothing in its mouth, swallows potions
% and food, and destroys any other object (gulp/5); then it steps on. It
% scores gems and opens a door with its key. A step into a puddle, or any step of a wet head, lays a wet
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
% object, as the runner does; a kept object that fails leaves it fumbling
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
% straight). Both bounce off walls the photon's way, stalling and looking
% at two cells (a line follower blocked on an orthogonal step reflects at
% once), put out a flame they fly into, and wait beside a player.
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
% gems, spikes, crates, doors, objects lying on the floor, eyes, wires,
% drains and burning fixtures) is a fixture, fixed(K), and so are the
% debris of the death throes, whose fragments wander but block like a
% wall, and a pushed object in motion, fixed(imp(K, D)) (which made room
% for rope among the 16 top-level kinds). The grouping is for
% the compiler. A rule that looks at whatever is next to it would otherwise
% be tabulated over every neighbor state, and the player's states run into
% the thousands. Such rules call helpers like harmless/1 below instead, which
% list the kinds of state by pattern, one clause each; the compiler unfolds
% the call into one case per kind, keyed on the few fields that case reads
% (it unfolds at most 16 clauses at a time). With the fixtures as one kind,
% a rule that treats them alike takes one case where it would take twenty.
% A rule that ignores its neighbor leaves it a free variable, which is one
% case for every neighbor. A rule whose source state is a variable would
% make the game layer's per-state tables key on whole states, so the pipe
% rules are written out once for each rider. The top-level kinds are kept
% to 16, which keeps the compiled dispatch on both cells' kinds.
%
% --- what is left out --------------------------------------------------------
%
% Gems are collected by walking into them, as in gems.pl, not carried. A
% junction never lets the player out onto floor. There is one hand-made
% level and no lives; the level generator (the last step of
% spec/pipeline-snake.md) is not built. Apples are placed in the level, not
% grown.

world(moore).                               % directions clockwise from east: 0 east, 1 south-east, 2 south, ...
% Everything but the projectiles keeps to the four orthogonal directions,
% 0 east, 2 south, 4 west and 6 north (y down): their states hold only
% those, and every rule that names no direction of its own acts only along
% them, dir(D), orth(D).
orth(D) :- is_orthogonal(D).

% --- parameters -------------------------------------------------------------

inv_size(2).                                % inventory slots
key_color(red). key_color(blue). key_color(green). key_color(yellow).   % one key and door per color
% the objects (spec/pipeline-queue.md, "Objects, revised"). The full list
% is 25 in 5-bit slots: keys of 4 colors; potions of strength, fire
% resistance, healing and an unknown potion; food; the pick-axe (which also
% turns pipes), sword, stick, torch and shield; full and empty buckets; a
% match and a flask of oil; a bow, a quiver and a fire quiver; a bomb; two
% kinds of magic scroll (their effects are still to be decided); a coil of
% rope. With 5-bit slots Pipeline had 638,355 states; the native compiler
% built it (199 s), but the browser's compiler ran out of its 1 GB stack.
% So 15 objects are carried (core_object/1, 4-bit slots; the stick took the
% shield's place when trees came, since cutting a tree gives one) and the other 10
% (extra_object/1) have their rules and looks defined and come back with
% full_objects/0 once the browser's compiler has room
% (spec/pipeline-next.md, "Compiler notes").
object(O) :- core_object(O).
object(O) :- full_objects, extra_object(O).
full_objects :- fail.
core_object(red_key).
core_object(O) :- potion(O).
core_object(food).                          % any food: +1, +2 or 0 hit points when eaten
core_object(pickaxe). core_object(sword). core_object(stick).
core_object(water).                         % a full bucket
core_object(bucket).                        % an empty one
core_object(match).
core_object(bow). core_object(quiver).
core_object(coil).                          % a coil of rope (see "rope")
extra_object(K) :- key_item(_, K), K \== red_key.
extra_object(shield). extra_object(torch). extra_object(oil). extra_object(firequiver).
extra_object(bomb). extra_object(gold_scroll). extra_object(silver_scroll).
% (objects are atoms: an object with a field, key(C), made each slot a
% tagged union with sparse codes, 105 where 26 values would do, and the
% tables of rules reading two slots and an object went over budget)
key_item(red, red_key). key_item(blue, blue_key). key_item(green, green_key). key_item(yellow, yellow_key).
potion(strength). potion(fireres). potion(health). potion(unknown).

% hit points, and the one buff or debuff a runner has at a time
max_hp(8).
hp(H) :- max_hp(M), between(1, M, H).
buff(none). buff(strength). buff(fireres). buff(berserk). buff(invis).
buff(speed). buff(poisoned). buff(burning).
% what may happen on one beat of a runner's clock, as chances: a buff
% wears off, a debuff costs a hit point or wears off (see "hit points");
% a fast runner has twice the beats, so speed wears off at half the chance
wears_off(strength, 0.01).
wears_off(fireres, 0.008). wears_off(berserk, 0.008). wears_off(invis, 0.008).
wears_off(speed, 0.004).
wears_off(burning, 0.05). wears_off(poisoned, 0.025).
bleeds(burning, 0.16). bleeds(poisoned, 0.08).
% the chance a push of each mass wears strength off
push_wear(runner, 0.3). push_wear(barrel, 0.1). push_wear(crate, 0.2). push_wear(block, 0.4). push_wear(pulley, 0.4). push_wear(herb, 0.05).
toxic(poison(dense), 3.0). toxic(poison(light), 1.5). toxic(venom, 1.5).   % poisoning a runner next to it, per bond
scorch_hp(3).                               % a flame's damage (fire resistance: 1; a berserker takes one less)
plasma_hp(2).                               % plasma's damage, per contact
plasma_rate(6.0).                           % plasma hurting a runner next to it, per bond
plasma_kill(1.0).                           % and killing it outright (not with fire resistance), per bond
eye_pulses(2).                              % the most pulses an eye can hold
throw_range(3).                             % cells a thrown object can fly
quiver_wear(0.1).                           % the chance that an arrow fired uses up the quiver

pace(6).                                    % the player's steps a second
pipe_pace(10).                              % cells a second in a pipe
flame_pace(2).                              % a flame's steps a second
% once a beat's delay is over, a clocked cell acts at a hundred times its
% pace, so it keeps time with its clock (snake.pl's beat_rate)
beat(R) :- pace(P), R is 100 * P.
pipe_beat(R) :- pipe_pace(P), R is 100 * P.
flame_beat(R) :- flame_pace(P), R is 100 * P.
fast(30).                                   % impulses, pulses and flights: no clock

% fire and water
flammable(wood). flammable(crate). flammable(barrel). flammable(herb).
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
health_units(4).                            % a potion of healing
guard_units(2).                             % a potion of fire resistance
head_drying(0.2).                           % the chance a wet head dries with a step
pulse_emit(1).                              % the segment ahead of the tail taking up a pulse, a second
pulse_rate(60).                             % a pulse passing on or dying, a second
pulse_pass(0.5).                            % the chance a segment passes a pulse on (q)
point_fade(0.01).                           % the chance a tail-proximity point fades with a step
long_shove(0.8). short_shove(0.3).          % a push a beat succeeding, in a snake that is not short and one that is
long_bite(1.0). short_bite(0.3).            % a bite tried at a runner in front, a beat (it lands as "combat" says: half the time on a runner with no bonuses)
bite_hp(2).                                 % what a bite costs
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

% pushing: masses, and the floor's friction
pushable(barrel). pushable(crate). pushable(block). pushable(pulley). pushable(herb).
mass(barrel, 1). mass(crate, 2). mass(block, 4). mass(pulley, 4). mass(herb, 1).
friction(0.1).

% the chance that a use works; a failure still costs the beat
odds(match, 0.7).                           % a match that fails is used up all the same
odds(pickaxe, 0.8).                         % a pick-axe that fails is kept
odds(sword, 0.9).                           % a sword cutting a stick from a wooden wall
odds(water, 1).
odds(bucket, 1).
odds(torch, 1).
odds(oil, 1).
% odds(O, B, Q): with buff B; a berserker's pick-axe never fails
odds(pickaxe, berserk, 1).
odds(O, B, Q) :- odds(O, Q), buff(B), \+ ( O == pickaxe, B == berserk ).
failed(match, none).                        % what is left in hand after a failure
failed(pickaxe, pickaxe).
failed(sword, sword).

% --- states -------------------------------------------------------------------

cell(floor).
cell(puddle(T)) :- terrain(T).                         % water on the floor, over terrain T
cell(ground(T)) :- terrain(T), T \== earth.           % bare ground other than earth (see "terrain")
cell(fixed(K)) :- fixture(K).
cell(pipe(S)) :- segment(S).
fixture(imp(K, D)) :- pushable(K), orth(D).       % a crate, barrel, block or pulley pushed toward D
cell(m(D)) :- orth(D).                            % a flame heading D
cell(fly(O, D, N)) :- object(O), orth(D), throw_range(K), between(1, K, N).
cell(me(I, H, B, F, Tie)) :- inventory(I), hp(H), buff(B), orth(F), tie(Tie).

cell(gas(K, earth)) :- gaseous(K, _, _, _, _).   % (gases keep to bare earth: the field is always earth, see "terrain")                % a particle of gas
cell(pp(S, I, H, D)) :- rider_at(S), inventory(I), hp(H), orth(D).   % (the segment and the traversal state as one field: jl and jb a junction left_tried and both_tried)
rider_at(h). rider_at(v). rider_at(j). rider_at(jl). rider_at(jb).
rider_at(shove).                            % (not in a pipe: a runner shoved by an impulse, see "wind")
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
fixture(sky(P)) :- daypart(P).                         % a window to the sky, lit by day
fixture(K) :- debris(K).                               % the death throes: doom(N), burst, frag
fixture(vent(K)) :- vented(K).                         % a crack in the rock puffing out gas K
fixture(dw(K, N)) :- wall_kind(K), direction(N).       % a directed castle wall, outward normal N
fixture(K) :- pushable(K).
fixture(fire(K)) :- burns(K).                          % a burning fixture or snake segment
fixture(obj(O)) :- object(O).                          % an object lying on the floor
fixture(door(C)) :- key_color(C).
fixture(wire(D, S)) :- orth(D), pulse(S).
fixture(eye(D, N, Ph)) :- orth(D), eye_pulses(K), between(0, K, N), phase(Ph).
cell(rope(K, I, O, T)) :- rope_kind(K), rport(I), rport(O), tension(T), ( I == null ; I \== O ).   % a unit of rope (see "rope")

segment(h). segment(v). segment(j).
traversal(h, entered). traversal(v, entered).
traversal(j, entered). traversal(j, left_tried). traversal(j, both_tried).
pulse(off). pulse(on).
pj_kind(ray). pj_kind(bres).
pj_kind(fire) :- object(firequiver).             % (fire arrows only when fire quivers are carried: they doubled the rays' cases)
ray_kind(ray). ray_kind(fire) :- object(firequiver).                   % a fire arrow flies as a ray does
wall_kind(outer). wall_kind(inner).
pj_mode(go). pj_mode(stall). pj_mode(open). pj_mode(seen).
pj_turn(ray, 0). pj_turn(fire, 0) :- object(firequiver).
pj_turn(bres, T) :- member(T, [0, 1, 7]).
phase(armed). phase(seen). phase(spent).
wetness(dry). wetness(wet). wetness(burning).
soak(dry). soak(wet).                            % whether a snake's head is wet
debris(doom(N)) :- between(0, 5, N).
debris(burst).
debris(frag).
% rope (see "rope"): a runner's tie, and the units of a rope
tie(none). tie(loose). tie(taut).
roped(loose). roped(taut).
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

% an inventory: inv_size/1 slots, each an object or none
inventory(I) :- inv_size(K), slots(K, I).
slots(0, []).
slots(K, [S|T]) :- K > 0, slot(S), K1 is K - 1, slots(K1, T).
slot(none).
slot(O) :- object(O).
% what a snake can hold in its mouth: the keys carried, a pick-axe, a
% sword, buckets and a match, at most 8 values in 3 bits (a fourth bit
% doubled the clock bounds' tables of the head; see spec/pipeline-next.md,
% "Compiler notes")
mouth(none).
mouth(K) :- key_item(_, K), object(K).
mouth(pickaxe). mouth(sword). mouth(water). mouth(bucket). mouth(match).
empty_inventory(I) :- inv_size(K), nones(K, I).
nones(0, []).
nones(K, [none|T]) :- K > 0, K1 is K - 1, nones(K1, T).

% list helpers (the allowed builtins have no append/3)
snoc([], X, [X]).
snoc([Y|T], X, [Y|T2]) :- snoc(T, X, T2).
% split_last(L, Front, Last): L is Front followed by Last
split_last([X], [], X).
split_last([X, Y|T], [X|F], L) :- split_last([Y|T], F, L).
% the first slot holding O taken out, the rest moved up, none added at the end
take(O, [O|T], I) :- snoc(T, none, I).
take(O, [X|T], [X|I]) :- X \== O, take(O, T, I).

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
harmless(me(_, _, _, _, _)). harmless(pp(_, _, _, _)).
harmless(hd(_, _, _, _, _, _)). harmless(lh(_, _, _, _, _)). harmless(sn(_, _, _, _, _, _, _)). harmless(ph(_, _, _, _, _)).
harmless(pj(_, _, _, _, _)).
% lethal(X, B): what kills a runner with buff B who walks in (a flame
% hurts instead, see "hit points")
lethal(fixed(spikes), B) :- buff(B).
lethal(fixed(fire(_)), B) :- buff(B), B \== fireres.
lethal(gas(plasma, _), B) :- buff(B).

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
% the player's beat rate.
arrow(D, R) :- key_dir(K, D), beat(B), key(K, G), R = B * G.
% the arrow's rate times the chance Q of one outcome
arrow(D, Q, R) :- key_dir(K, D), beat(B), key(K, G), BQ is B * Q, R = BQ * G.

% A step is a beat of the runner's clock, so what a beat may do to its
% buff or hit points (fate/5, see "hit points") happens with the step.
me(I, H, B, _, none) + X => X + me(I, H2, B2, D, none) @ R :- dir(D), pace_into(X, Qp), swap, fate(B, H, B2, H2, Q0), Q is Q0 * Qp, arrow(D, Q, R).   % (a thin gas it walks into is scattered)
me(I, H, B, _, none) + X => me(I, H, B, D, none) + X @ R :- dir(D), slowed_into(X, Q), reset_clock(home), arrow(D, Q, R).   % (slowed by its terrain: the beat goes by)
me(I, H, B, _, none) + puddle(T) => Y + me(I, H2, B2, D, none) @ R :- dir(D), under(T, Y), swap, doused(B, B1), fate(B1, H, B2, H2, Q), arrow(D, Q, R).   % (water puts out burning)
me(I, H, B, _, none) + fixed(gem) => floor + me(I, H2, B2, D, none) @ R :- dir(D), swap, gain(gems, 1), fate(B, H, B2, H2, Q), arrow(D, Q, R).
me(_, H, B, _, _) + X => fixed(dead) + X @ R :- dir(D), open(X), fatal(B, H, Q), remove(source), arrow(D, Q, R).
me(I, H, B, _, _) + pipe(S) => floor + pp(S, I, H, D) @ R :- dir(D), enters(S, D), rides(B), swap, arrow(D, R).   % (every buff gone)
me(I, H, B, _, none) + fixed(door(C)) => floor + me(I2, H, B, D, none) @ R :- dir(D), key_item(C, K), take(K, I, I2), swap, arrow(D, R).
me(I, H, B, _, Tie) + fixed(K) => me(I, H, B2, D, Tie) + fixed(imp(K, D)) @ R :- dir(D), pushable(K), \+ threads(K, Tie), strain(K, B, B2, Q), reset_clock(home), arrow(D, Q, R).   % (a push takes the beat even when the runner's state stays as it was)
me(_, _, B, _, _) + X => fixed(dead) + X @ R :- dir(D), lethal(X, B), remove(source), arrow(D, R).
% a flame in the way burns (see "hit points"), and a runner with fire
% resistance walking into a fire is burned for a hit point and kept out
me(I, H, B, _, Tie) + m(E) => me(I, H2, B2, D, Tie) + m(E) @ R :- dir(D), scorched(B, H, B2, H2), arrow(D, R).
me(_, H, B, _, _) + m(E) => fixed(dead) + m(E) @ R :- dir(D), scorch_kills(B, H), remove(source), arrow(D, R).
me(I, H, B, _, Tie) + fixed(fire(K)) => me(I, H2, B, D, Tie) + fixed(fire(K)) @ R :- dir(D), B == fireres, H > 1, H2 is H - 1, arrow(D, R).
me(_, H, B, _, _) + fixed(fire(K)) => fixed(dead) + fixed(fire(K)) @ R :- dir(D), B == fireres, H == 1, remove(source), arrow(D, R).
% blocked: turn to face the obstacle
me(I, H, B, F, Tie) + pipe(S) => me(I, H, B, D, Tie) + pipe(S) @ R :- dir(D), F \== D, \+ enters(S, D), arrow(D, R).
me(I, H, B, F, Tie) + pipe(S) => me(I, H, B, D, Tie) + pipe(S) @ R :- dir(D), F \== D, enters(S, D), barred(B), arrow(D, R).   % (poisoned, burning or berserk: kept out)
me(I, H, B, F, Tie) + fixed(door(C)) => me(I, H, B, D, Tie) + fixed(door(C)) @ R :- dir(D), F \== D, key_item(C, K), \+ member(K, I), arrow(D, R).
me(I, H, B, F, Tie) + fixed(K) => me(I, H, B, D, Tie) + fixed(K) @ R :- dir(D), F \== D, pushable(K), \+ threads(K, Tie), weak(B), arrow(D, R).
me(I, H, B, F, Tie) + fixed(K) => me(I, H, B, D, Tie) + fixed(K) @ R :- dir(D), F \== D, solid(K), arrow(D, R).
me(I, H, B, F, Tie) + X => me(I, H, B, D, Tie) + X @ R :- dir(D), F \== D, harmless(X), arrow(D, R).
% a poisoned, burning or berserk runner cannot enter a pipe; any other
% buff is lost on the way in
barred(poisoned). barred(burning). barred(berserk).
rides(none). rides(strength). rides(fireres). rides(invis). rides(speed).
% strength lets a runner push; so does a berserker's rage
strong(strength). strong(berserk).
weak(B) :- buff(B), \+ strong(B).
solid(wall). solid(rock). solid(dead). solid(bars). solid(obj(_)). solid(wire(_, _)). solid(eye(_, _, _)).
solid(wood). solid(drain). solid(lamp). solid(sky(_)).
solid(K) :- plant(K).
solid(K) :- debris(K).
solid(vent(_)).
solid(dw(_, _)).


% --- the inventory: get/drop, throw, use ----------------------------------------

key_code(get, g). key_code(throw, t). key_code(use, u). key_code(fire, f). key_code(breathe, b).
key_repeat(get, inf, inf). key_repeat(throw, inf, inf). key_repeat(use, inf, inf). key_repeat(fire, inf, inf).
key_repeat(breathe, 0, 0).   % (active while held: a moving head's step reads the arrows, which releases a latched tap)
key_latch(_, 400).   % a tap waits 0.4 s for the beat that takes it
pressed(K, R) :- beat(B), key(K, G), R = B * G.
% the key's rate times the chance Q of one outcome
pressed(K, Q, R) :- beat(B), key(K, G), BQ is B * Q, R = BQ * G.

% g: rotate [front | slots] by one; the front is bare floor (none) or an object
me(I, H, B, F, Tie) + floor => me(I2, H, B, F, Tie) + Y @ R :- dir(F), split_last([none|I], I2, Out), lying(Y, Out), I2 \== I, pressed(get, R).
me(I, H, B, F, Tie) + fixed(obj(O)) => me(I2, H, B, F, Tie) + Y @ R :- dir(F), split_last([O|I], I2, Out), lying(Y, Out), pressed(get, R).
lying(floor, none).
lying(fixed(obj(O)), O) :- object(O).

% t: the first object flies off from the cell in front
me([O|T], H, B, F, Tie) + X => me(I2, H, B, F, Tie) + fly(O, F, N) @ R :- dir(F), open(X), object(O), snoc(T, none, I2), throw_range(N), pressed(throw, R).

% u: drink the potion or eat the food in the first slot (see "hit
% points"), or use the first object on the cell in front. A use works with
% the object's odds/3; a failure is used up or kept as failed/2 says, and
% a kept one spends the beat (reset_clock/1). (Drinking ignores the cell in
% front, so its rule names one direction, dir(0), rather than the four.)
me([O|T], H, B, F, Tie) + X => me([none|T], H2, B2, F, Tie) + X @ R :- dir(0), drink(O, H, B, H2, B2, Q), pressed(use, Q, R).   % (the slot is left empty: moving the rest up would key the table on them)
me([O|T], H, B, F, Tie) + X => me(I2, H, B, F, Tie) + Y @ R :- dir(F), works(O, F, X, Y, L), in_hand(L, T, I2), odds(O, B, Q), pressed(use, Q, R).
me([O|T], H, B, F, Tie) + X => me(I2, H, B, F, Tie) + X @ R :- dir(F), acts_on(O, X), failed(O, none), snoc(T, none, I2), odds(O, B, Q), Q1 is 1 - Q, pressed(use, Q1, R).
me([O|T], H, B, F, Tie) + X => me([O|T], H, B, F, Tie) + X @ R :- dir(F), acts_on(O, X), failed(O, O), odds(O, B, Q), Q < 1, Q1 is 1 - Q, reset_clock(home), pressed(use, Q1, R).   % (a fumble: nothing changes, but the beat is spent)

% f: with a bow and a quiver in the inventory (any slots), fire an arrow
% onto the floor in front, a projectile flying the way the runner faces
% (see "projectiles"). One arrow in ten uses up the quiver (quiver_wear/1).
me(I, H, B, F, Tie) + X => me(I, H, B, F, Tie) + pj(K, go, F, 0, G2) @ R :- dir(F), earthy(X, G2), armed(I, K, _), quiver_wear(Q), Q1 is 1 - Q, reset_clock(home), pressed(fire, Q1, R).   % (a shot takes the beat)
me(I, H, B, F, Tie) + X => me(I2, H, B, F, Tie) + pj(K, go, F, 0, G2) @ R :- dir(F), earthy(X, G2), armed(I, K, Qv), take(Qv, I, I2), quiver_wear(Q), pressed(fire, Q, R).
% armed(I, K, Qv): a bow and a quiver Qv in I shoot arrows of kind K: a
% fire quiver fire arrows (when there is one), a quiver plain ones
armed(I, fire, firequiver) :- member(bow, I), member(firequiver, I).
armed(I, ray, quiver) :- member(bow, I), member(quiver, I), \+ member(firequiver, I).
% what is left in the first slot after a use: the object it became, or the
% next object moved up when it was used up
in_hand(none, T, I) :- snoc(T, none, I).
in_hand(L, T, [L|T]) :- object(L).

% works(O, F, X, Y, L): O used facing F turns X into Y and becomes L (none:
% used up). A pick-axe turns a straight pipe (and is kept) or breaks a
% wall (and is used up); a sword cuts a stick from a wooden wall; both
% cut rope; a full bucket puts out a flame or a fire and is then empty, an
% empty bucket fills from a puddle or a drain, and a match lights a
% flammable fixture, or a flame heading F on bare floor. A torch lights a
% flammable fixture and is kept. A match or a torch sets off a bomb. Oil
% poured on a stick makes a torch, on a quiver a fire quiver. A burning
% snake segment put out is floor.
works(pickaxe, _, pipe(S), pipe(S2), pickaxe) :- turned(S, S2).
works(pickaxe, _, fixed(wall), floor, none).
works(pickaxe, _, fixed(wood), floor, none).
works(O, _, rope(K, _, _, _), Y, O) :- blade(O), cut_rope(K, Y).   % (cutting rope keeps the blade)
works(O, _, fixed(P), fixed(C), O) :- blade(O), cutting(P, C).   % (a blade cuts a tree into a stick and a bush into a herb)
works(sword, _, fixed(wood), fixed(obj(stick)), sword) :- object(stick).
works(torch, _, fixed(K), fixed(fire(K)), torch) :- flammable(K).
works(O, _, fixed(obj(bomb)), gas(plasma, _), L) :- fuse(O, L).
% (works/5 is kept to 16 clauses or fewer, the most the compiler unfolds)
turned(h, v). turned(v, h).
fuse(match, none). fuse(torch, torch).
works(oil, _, fixed(obj(stick)), fixed(obj(torch)), none).
works(oil, _, fixed(obj(quiver)), fixed(obj(firequiver)), none).
works(water, _, m(D), floor, bucket) :- orth(D).
works(water, _, fixed(fire(K)), Y, bucket) :- doused(K, Y).
works(bucket, _, puddle(T), Y, water) :- under(T, Y).
works(bucket, _, fixed(drain), fixed(drain), water).
works(match, _, fixed(K), fixed(fire(K)), none) :- flammable(K).
works(match, F, floor, m(F), none) :- orth(F).
acts_on(O, X) :- works(O, _, X, _, _).
doused(K, fixed(K)) :- flammable(K).
doused(snake, floor).
doused(rope, floor).

% --- hit points -----------------------------------------------------------------
%
% A runner has max_hp/1 (8) hit points and at most one buff or debuff:
% none, strength, fireres (fire resistance), berserk, invis (invisible,
% drawn faint), speed, poisoned or burning. Drinking a potion or catching
% a debuff replaces whatever it had. A poisoned, burning or berserk runner
% cannot enter a pipe; entering one takes any other buff away.
%
% The runner acts on its clock, so whatever happens to it over time
% happens on its beats: fate(B, H, B2, H2, Q) gives what one beat may do,
% each with its chance. A buff wears off (wears_off/2: strength about one
% beat in a hundred, fire resistance, berserker and invisibility a little
% less often), burning costs a hit point one beat in six and wears off
% one in twenty, poison costs one in twelve and wears off one in forty;
% burning and poison may well kill before they wear off. A step carries
% the beat's fate; standing still, the same chances come at pace/1 beats a
% second through tick reactions, so a burning runner loses about a hit
% point a second whether it walks or waits. Walking into a puddle puts out
% burning; a potion of healing usually cures poison.
%
% Damage, by hazard:
%   - spikes and walking into a fire kill outright (with fire resistance a
%     fire costs a hit point and keeps the runner out);
%   - a flame, walking into the runner or walked into, costs scorch_hp/1
%     (3) hit points and sets the runner burning; with fire resistance it
%     costs one and does not set it alight; a berserker takes one less;
%   - plasma next to the runner costs plasma_hp/1 (2) at plasma_rate/1 per
%     bond and kills outright at plasma_kill/1 per bond (both: hit points,
%     with a chance of death); fire resistance halves the damage and saves
%     it from the kill; walking into plasma kills;
%   - poison gas next to the runner poisons it (toxic/2).
% Any damage that takes the last hit point kills.
%
% Potions and food are used with u, with the chances drink/6 gives (side
% effects included). Strength or berserker rage lets the runner push any
% pushable object (see "pushing"); each push wears strength off with
% push_wear/2, more often for heavier objects (rage wears off only with
% time). A berserker's pick-axe never fails, and an invisible runner is
% not seen by eyes. A fast runner's clock runs at twice the pace.
%
% (Hit points are drawn as pips over the runner and the buff tints it; a
% game meter can only count what its owner's own reactions gain, and most
% damage comes from the other cell's side.)
fate(B, H, B, H, Q) :- hp(H), buff(B), fade(B, Q0), bleed(B, Q1), Q is 1 - Q0 - Q1.
fate(B, H, none, H, Q) :- hp(H), wears_off(B, Q).
fate(B, H, B, H2, Q) :- hp(H), H > 1, bleeds(B, Q), H2 is H - 1.
fade(B, Q) :- ( wears_off(B, Q0) -> Q = Q0 ; Q = 0 ).
bleed(B, Q) :- ( bleeds(B, Q0) -> Q = Q0 ; Q = 0 ).
fatal(B, 1, Q) :- bleeds(B, Q).
doused(burning, none).
doused(B, B) :- buff(B), B \== burning.
% the changes alone, for the ticks of a runner standing still
changes(B, H, B2, H2, Q) :- fate(B, H, B2, H2, Q), ( B2 \== B ; H2 \== H ).
me(I, H, B, F, Tie) + X => me(I, H2, B2, F, Tie) + X @ R :- dir(0), changes(B, H, B2, H2, Q), pace(P), R is P * Q.
me(_, H, B, _, _) + X => fixed(dead) + X @ R :- dir(0), fatal(B, H, Q), remove(source), pace(P), R is P * Q.
% hurt(B, H, N, H2): N hit points of damage, one less for a berserker,
% leave H2 of H; slain(B, H, N): they take the last one
hurt(B, H, N, H2) :- hp(H), buff(B), cut(B, N, N1), H2 is H - N1, H2 >= 1.
slain(B, H, N) :- hp(H), buff(B), cut(B, N, N1), N1 >= H.
cut(berserk, N, N1) :- N1 is max(1, N - 1).
cut(B, N, N) :- buff(B), B \== berserk.
% a flame: three hit points and burning, or one with fire resistance
scorched(fireres, H, fireres, H2) :- hurt(fireres, H, 1, H2).
scorched(B, H, burning, H2) :- buff(B), B \== fireres, scorch_hp(N), hurt(B, H, N, H2).
scorch_kills(fireres, H) :- slain(fireres, H, 1).
scorch_kills(B, H) :- buff(B), B \== fireres, scorch_hp(N), slain(B, H, N).
% plasma: two hit points (one with fire resistance), and a chance of death
gas(plasma, Ggas0) + me(I, H, B, F, Tie) => gas(plasma, Ggas0) + me(I, H2, B, F, Tie) @ R :- dir(Dn), orth(Dn), plasma_hp(N0), resisted(B, N0, N), hurt(B, H, N, H2), plasma_rate(R).
gas(plasma, Ggas0) + me(_, H, B, _, _) => gas(plasma, Ggas0) + fixed(dead) @ R :- dir(Dn), orth(Dn), plasma_hp(N0), resisted(B, N0, N), slain(B, H, N), remove(target), plasma_rate(R).
gas(plasma, Ggas0) + me(_, _, B, _, _) => gas(plasma, Ggas0) + fixed(dead) @ R :- dir(Dn), orth(Dn), buff(B), B \== fireres, remove(target), plasma_kill(R).
resisted(fireres, N, N1) :- N1 is max(1, N // 2).
resisted(B, N, N) :- buff(B), B \== fireres.
% poison gas
gas(K, Ggas0) + me(I, H, B, F, Tie) => gas(K, Ggas0) + me(I, H, poisoned, F, Tie) @ R :- dir(Dn), orth(Dn), toxic(K, R), buff(B), B \== poisoned.
% drink(O, H, B, H2, B2, Q): drinking or eating O takes hit points H and
% buff B to H2 and B2, with chance Q. A runner has one buff at a time, so
% a potion's side effect replaces its main effect: strength is berserker
% rage half the time; fire resistance is speed a third of the time and
% berserker rage a third; healing restores every hit point and cures
% poison two times in three; the unknown potion is invisibility or poison.
% Food is a good meal (+1, half the time), an excellent one (+2, a
% quarter) or spoiled (nothing).
drink(strength, H, _, H, strength, 0.5) :- hp(H).
drink(strength, H, _, H, berserk, 0.5) :- hp(H).
drink(fireres, H, _, H, B2, Q) :- hp(H), member(B2, [fireres, speed, berserk]), Q is 1 / 3.
drink(health, _, poisoned, M, none, Q) :- max_hp(M), Q is 2 / 3.
drink(health, _, poisoned, M, poisoned, Q) :- max_hp(M), Q is 1 / 3.
drink(health, _, B, M, B, 1) :- buff(B), B \== poisoned, max_hp(M).
drink(unknown, H, _, H, invis, 0.5) :- hp(H).
drink(unknown, H, _, H, poisoned, 0.5) :- hp(H).
drink(food, H, B, H2, B, Q) :- meal(N, Q), hp(H), buff(B), max_hp(M), H2 is min(M, H + N).
meal(1, 0.5). meal(2, 0.25). meal(0, 0.25).

% --- combat ---------------------------------------------------------------------
%
% A fight is a pair reaction between an attacker and a defender. Each side's
% bonuses are summed (attack/4 and defense/3 below), and an attack hits with
% chance 1 / (1 + exp(-(A - D))), a logistic in the difference of the
% attacker's attack bonus A and the defender's defense bonus D, worked out
% at compile time for each pair of states.
%
% Bonuses: class (fighter +2, ranger +1, thief 0, magic user -1) and level
% (0 at level 1, +1 a level above it) count for attack and defense; runners
% have no class or level fields yet, so every runner is a thief of level 1
% (class_level/2). A weapon in the first slot adds to attack (pick-axe +2,
% sword +3, stick +1, bare hands 0), and a shield worn in the last slot
% adds 1 to defense (a shield in any slot made the bite's analysis
% enumerate every inventory beside the head's fields, past the compile
% budget). Buffs, as attack and defense: strength +1 and +1, fire
% resistance -1 and +2, berserker +2 and -1, invisibility +3 and +2, speed
% +2 and +3, poisoned -2 and -1, burning -1 and -2.
%
% The fights so far: a runner cutting a snake segment with a weapon (a
% snake's defense is 0), a lone head cutting with the weapon in its mouth,
% and a snake biting a runner (a snake's attack is 0). A weapon used to
% fight may break: a stick easily, a pick-axe now and then, a sword
% rarely (breaks/2).
class_bonus(fighter, 2). class_bonus(ranger, 1). class_bonus(thief, 0). class_bonus(magic, -1).
class_level(thief, 1).                      % every runner, for now
weapon(pickaxe, 2). weapon(sword, 3). weapon(stick, 1).
breaks(stick, 0.25). breaks(pickaxe, 0.05). breaks(sword, 0.01).
buff_bonus(none, 0, 0).                     % buff_bonus(B, Attack, Defense)
buff_bonus(strength, 1, 1).
buff_bonus(fireres, -1, 2).
buff_bonus(berserk, 2, -1).
buff_bonus(invis, 3, 2).
buff_bonus(speed, 2, 3).
buff_bonus(poisoned, -2, -1).
buff_bonus(burning, -1, -2).
rank_bonus(N) :- class_level(C, L), class_bonus(C, N0), N is N0 + L - 1.
wields(O, N) :- ( weapon(O, N0) -> N = N0 ; N = 0 ).
% attack(O, B, G, A): a runner holding O in its first slot, with buff B,
% standing on terrain G
attack(O, B, G, A) :- slot(O), buff_bonus(B, BA, _), rank_bonus(N), wields(O, W), footing(G, TA, _), A is N + W + BA + TA.
% defense(Sh, B, G, D): a runner with Sh in its last slot and buff B, on G
defense(Sh, B, G, D) :- slot(Sh), buff_bonus(B, _, BD), rank_bonus(N), ( Sh == shield -> S = 1 ; S = 0 ), footing(G, _, TD), D is N + S + BD + TD.
% footing(G, Attack, Defense): mud -1 and -1, paved ground +1 defense
footing(earth, 0, 0). footing(grass, 0, 0). footing(mud, -1, -1). footing(paved, 0, 1).
hit_chance(A, D, P) :- P is 1 / (1 + exp(-(A - D))).
snake_attack(0). snake_defense(0).

% --- pushing --------------------------------------------------------------------

% A pushed crate, barrel or block carries the impulse imp(K, D) and moves if
% the cell beyond is floor (or a puddle, which it splashes away). A
% pushable object ahead takes the impulse on with chance passes/3, and with
% the rest of the chance it fizzles. Anything else stops it. The player
% follows into the gap (one push spent), or stays.
fixed(imp(K, D)) + X => floor + fixed(K) @ R :- dir(D), slides(X), fast(R).
fixed(imp(K, D)) + fixed(J) => fixed(K) + fixed(imp(J, D)) @ R :- dir(D), passes(K, J, Q), fast(F), R is F * Q.
fixed(imp(K, D)) + fixed(J) => fixed(K) + fixed(J) @ R :- dir(D), passes(K, J, Q), fast(F), R is F * (1 - Q).
fixed(imp(K, D)) + fixed(J) => fixed(K) + fixed(J) @ R :- dir(D), pushable(K), immovable(J), fast(R).
fixed(imp(K, D)) + X => fixed(K) + X @ R :- dir(D), pushable(K), halts(X), fast(R).
% the share of velocity an elastic collision passes from mass M1 to M2,
% at most all of it, less the friction
passes(K, J, Q) :- mass(K, M1), mass(J, M2), friction(Mu), Q is min(1, 2 * M1 / (M1 + M2)) * (1 - Mu).
immovable(wall). immovable(rock). immovable(gem). immovable(spikes). immovable(dead).
immovable(bars). immovable(wood). immovable(drain). immovable(fire(_)). immovable(obj(_)). immovable(lamp). immovable(sky(_)).
immovable(K) :- plant(K).
immovable(door(_)). immovable(wire(_, _)). immovable(eye(_, _, _)).
immovable(K) :- debris(K).
immovable(vent(_)).
immovable(dw(_, _)).
immovable(imp(_, _)).
halts(pipe(_)). halts(ground(_)). halts(m(_)). halts(fly(_, _, _)). halts(rope(_, _, _, _)).
halts(me(_, _, _, _, T)) :- roped(T).   % (an untied runner takes the impulse, see "wind")
halts(pp(_, _, _, _)).
halts(hd(_, _, _, _, _, _)). halts(lh(_, _, _, _, _)). halts(sn(_, _, _, _, _, _, _)). halts(ph(_, _, _, _, _)).
halts(pj(_, _, _, _, _)).
% strain(K, B, Q): a push of K leaves the pusher's strength B with chance Q
strain(K, strength, strength, Q) :- push_wear(K, W), Q is 1 - W.
strain(K, strength, none, W) :- push_wear(K, W).
strain(K, berserk, berserk, 1) :- push_wear(K, _).          % (a berserker's rage does not wear off by pushing)
stays(fixed(_)). stays(pipe(_)). stays(m(_)). stays(fly(_, _, _)). stays(puddle(_)). stays(ground(_)). stays(gas(plasma, _)).   % occupied, but no impulse
stays(me(_, _, _, _, _)). stays(pp(_, _, _, _)).
stays(hd(_, _, _, _, _, _)). stays(lh(_, _, _, _, _)). stays(sn(_, _, _, _, _, _, _)). stays(ph(_, _, _, _, _)).
stays(pj(_, _, _, _, _)).

% --- thrown objects -------------------------------------------------------------

% fly on over floor while the range lasts; land at the end of the range or
% before an obstacle; an object that lands before something it acts on is
% used on it, with its odds: it works and is gone or lies there as what it
% became, or it fails and is gone or lies there unchanged
fly(O, D, N) + X => floor + fly(O, D, N1) @ R :- dir(D), open(X), N > 1, N1 is N - 1, fast(R).
fly(O, D, 1) + X => fixed(obj(O)) + X @ R :- dir(D), open(X), fast(R).
fly(O, D, _) + X => Z + Y @ R :- dir(D), still(X), works(O, D, X, Y, L), lying(Z, L), odds(O, Q), fast(F), R is F * Q.
fly(O, D, _) + X => Z + X @ R :- dir(D), still(X), acts_on(O, X), failed(O, L), lying(Z, L), odds(O, Q), fast(F), R is F * (1 - Q).
fly(O, D, _) + X => fixed(obj(O)) + X @ R :- dir(D), still(X), \+ acts_on(O, X), fast(R).
fly(O, D, _) + X => fixed(obj(O)) + X @ R :- dir(D), harmless(X), fast(R).
fly(O, D, _) + ground(T) => fixed(obj(O)) + ground(T) @ R :- dir(D), fast(R).   % (it lands before ground other than earth)
still(fixed(_)). still(pipe(_)). still(m(_)). still(puddle(_)). still(gas(plasma, _)).   % what an object can act on, and the rest of its kinds

% --- pipes ----------------------------------------------------------------------

straight(h). straight(v).

% Two kinds of rider share the pipes: the runner, pp(S, T, Inv, D), and a
% lone snake's head, ph(S, T, Len, O, D), carrying its stored length and
% its object. Their rules are the same, written once for each.
% out(L, D, X, C): carrying L, a rider heading D leaves the pipe into X
% (floor, a puddle or a gem) as C: the runner on foot with no buff, or a
% lone head
out(runner(I, H), D, X, me(I, H, none, D, none)) :- landing(X), stepped_on(X, earth).
out(snake(Z, O), D, X, lh(D, go, Z, O, earth)) :- landing(X), stepped_on(X, earth).
landing(floor).
landing(ground(_)).
landing(puddle(_)).
landing(gas(K, _)) :- thin(K).
landing(fixed(gem)) :- gain(gems, 1).

% a straight segment: on into any segment, out onto floor, a puddle or a
% gem, killed by spikes, a flame or a fire, else bounce
pp(S, I, H, D) + pipe(Q) => pipe(S) + pp(Q, I, H, D) @ R :- dir(D), straight(S), segment(Q), swap, pipe_beat(R).
pp(S, I, H, D) + X => pipe(S) + C @ R :- dir(D), straight(S), out(runner(I, H), D, X, C), swap, pipe_beat(R).
pp(S, _, _, D) + X => fixed(dead) + X @ R :- dir(D), straight(S), lethal(X, none), remove(source), pipe_beat(R).
pp(S, I, H, D) + fixed(K) => pp(S, I, H, B) + fixed(K) @ R :- dir(D), straight(S), rebounds(K), back(D, B), pipe_beat(R).
pp(S, I, H, D) + X => pp(S, I, H, B) + X @ R :- dir(D), straight(S), harmless(X), back(D, B), pipe_beat(R).
pp(S, I, H, D) + X => pp(S, I, H, B) + X @ R :- dir(D), straight(S), unearthed(X), back(D, B), pipe_beat(R).   % (a rider comes out only onto earth)
ph(S, entered, Z, O, D) + pipe(Q) => pipe(S) + ph(Q, entered, Z, O, D) @ R :- dir(D), straight(S), segment(Q), swap, pipe_beat(R).
ph(S, entered, Z, O, D) + X => pipe(S) + C @ R :- dir(D), straight(S), out(snake(Z, O), D, X, C), swap, pipe_beat(R).
ph(S, entered, _, _, D) + X => fixed(dead) + X @ R :- dir(D), straight(S), lethal(X, none), remove(source), pipe_beat(R).
ph(S, entered, Z, O, D) + fixed(K) => ph(S, entered, Z, O, B) + fixed(K) @ R :- dir(D), straight(S), rebounds(K), back(D, B), pipe_beat(R).
ph(S, entered, Z, O, D) + X => ph(S, entered, Z, O, B) + X @ R :- dir(D), straight(S), harmless(X), back(D, B), pipe_beat(R).
ph(S, entered, Z, O, D) + X => ph(S, entered, Z, O, B) + X @ R :- dir(D), straight(S), unearthed(X), back(D, B), pipe_beat(R).   % (a lone head comes out only onto earth)
unearthed(ground(_)). unearthed(puddle(T)) :- terrain(T), T \== earth.
rebounds(K) :- solid(K).
rebounds(K) :- pushable(K).
rebounds(door(_)).

% a junction: left, then right, then ahead, then back; a turn enters only
% the straight segment aligned with it
pp(j, I, H, D) + pipe(Q) => pipe(j) + pp(Q, I, H, L) @ R :- dir(L), left(D, L), aligned(Q, L), swap, pipe_beat(R).
pp(j, I, H, D) + X => pp(jl, I, H, D) + X @ R :- dir(L), left(D, L), closed(X, L), pipe_beat(R).
pp(jl, I, H, D) + pipe(Q) => pipe(j) + pp(Q, I, H, Rt) @ R :- dir(Rt), right(D, Rt), aligned(Q, Rt), swap, pipe_beat(R).
pp(jl, I, H, D) + X => pp(jb, I, H, D) + X @ R :- dir(Rt), right(D, Rt), closed(X, Rt), pipe_beat(R).
pp(jb, I, H, D) + pipe(Q) => pipe(j) + pp(Q, I, H, D) @ R :- dir(D), aligned(Q, D), swap, pipe_beat(R).
pp(jb, I, H, D) + X => pp(jb, I, H, B) + X @ R :- dir(D), closed(X, D), back(D, B), pipe_beat(R).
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
closed(me(_, _, _, _, _), _). closed(pp(_, _, _, _), _).
closed(hd(_, _, _, _, _, _), _). closed(lh(_, _, _, _, _), _). closed(sn(_, _, _, _, _, _, _), _). closed(ph(_, _, _, _, _), _).
closed(pj(_, _, _, _, _), _).

% --- flames ---------------------------------------------------------------------

% a flame walks on over floor, goes out in a puddle (soaking it up), kills a
% player it walks into, and turns left at anything else
m(D) + floor => floor + m(D) @ R :- dir(D), flame_beat(R).
m(D) + puddle(T) => gas(steam, earth) + Y @ R :- dir(D), under(T, Y), flame_beat(R).      % (a puff of steam where it was)
m(D) + gas(K, _) => floor + m(D) @ R :- dir(D), inert(K), flame_beat(R).
m(D) + X => m(D) + fixed(dead) @ R :- dir(D), prey(X), remove(target), flame_beat(R).
% a flame that walks into a runner burns it (see "hit points") and turns left
m(D) + me(I, H, B, F, Tie) => m(L) + me(I, H2, B2, F, Tie) @ R :- dir(D), left(D, L), scorched(B, H, B2, H2), flame_beat(R).
m(D) + me(_, H, B, _, _) => m(D) + fixed(dead) @ R :- dir(D), scorch_kills(B, H), remove(target), flame_beat(R).
m(D) + X => m(L) + X @ R :- dir(D), blocks_flame(X), left(D, L), flame_beat(R).
prey(hd(_, _, _, _, _, _)). prey(lh(_, _, _, _, _)).
blocks_flame(fixed(_)). blocks_flame(pipe(_)). blocks_flame(m(_)). blocks_flame(fly(_, _, _)). blocks_flame(pp(_, _, _, _)).
blocks_flame(sn(_, _, _, _, _, _, _)). blocks_flame(ph(_, _, _, _, _)). blocks_flame(pj(_, _, _, _, _)).
blocks_flame(gas(K, _)) :- flammable_gas(K).   % (the fumes catch, from their side)
blocks_flame(gas(plasma, _)).
blocks_flame(ground(_)).   % (flames keep to bare earth, which leaves the terrain as it is)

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
% head steps in), a gem (scored), an object or a door (opened by its key,
% used up). An object the snake can carry is picked up by an empty mouth;
% a potion or a food is swallowed (swallowed/3); anything else is
% destroyed.
enter(floor, O, O, dry, 0, dry).
enter(gas(K, _), O, O, dry, 0, dry) :- thin(K).
enter(puddle(earth), O, O, wet, 0, dry).
enter(fixed(gem), O, O, dry, 0, dry) :- gain(gems, 1).
enter(fixed(obj(P)), O, O, dry, A, Soak) :- mouth(O), swallowed(P, A, Soak).
enter(fixed(obj(P)), none, P, dry, 0, dry) :- mouth(P), P \== none.
enter(fixed(obj(P)), O, O, dry, 0, dry) :- crushed(P, O).
% crushed(P, O): a head holding O destroys P: what it can neither carry
% nor swallow, and an object it could carry when its mouth is full
crushed(P, O) :- object(P), \+ mouth(P), \+ edible(P), mouth(O).
crushed(P, O) :- mouth(P), P \== none, mouth(O), O \== none.
edible(food).
edible(P) :- potion(P).
enter(fixed(door(C)), K, none, dry, 0, dry) :- key_item(C, K).
enter(rope(K, _, _, loose), O, O, dry, 0, dry) :- frail(K).
% walk_in/6: the same without objects, for a head with a body, which deals
% with an object ahead in place before it steps (gulp/5 below)
walk_in(floor, O, O, dry, 0, dry).
walk_in(gas(K, _), O, O, dry, 0, dry) :- thin(K).
walk_in(puddle(earth), O, O, wet, 0, dry).
walk_in(fixed(gem), O, O, dry, 0, dry) :- gain(gems, 1).
walk_in(fixed(door(C)), K, none, dry, 0, dry) :- key_item(C, K).
walk_in(rope(K, _, _, loose), O, O, dry, 0, dry) :- frail(K).   % (it breaks through loose rope)
% gulp(P, O, O2, A, Soak): a head holding O meets object P ahead and holds
% O2, eats A units and is soaked to Soak; the object is gone, and the head
% steps into its cell on its next beat (one beat for the swallowing; doing
% it within the step made the step's tables several times as large, and
% the browser's compiler ran out of memory)
gulp(P, O, O, A, Soak) :- mouth(O), swallowed(P, A, Soak).
gulp(P, none, P, 0, dry) :- mouth(P), P \== none.
gulp(P, O, O, 0, dry) :- crushed(P, O).
% swallowed(P, A, Soak): a potion wets the head like a drink of water;
% food, health and the protections add units of stored length (a head is
% wet or dry, so the protections do not make it wetter than other
% potions: a third level cost too much, see spec/pipeline-snake.md)
swallowed(food, A, dry) :- food_units(A).
swallowed(health, A, wet) :- health_units(A).
swallowed(P, A, wet) :- protection(P), guard_units(A).
swallowed(P, 0, wet) :- potion(P), \+ protection(P), P \== health.
protection(fireres).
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
% an object ahead is swallowed, picked up or destroyed in place, on a beat
% (with a unit more to store, which pays the tail back for the beat)
hd(I, go, S, O, Wh, Ghd0) + fixed(obj(P)) => hd(I, go, S2, O2, Wh2, Ghd0) + floor @ R :- facing(I, H), dir(H), gulp(P, O, O2, A, Soak), A1 is A + 1, eat(A1, S, S2), wettest(Wh, Soak, Wh2), ahead(H, 1, R).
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
veer_blocked(fixed(gem)). veer_blocked(fixed(obj(_))). veer_blocked(fixed(door(_))).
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
blocks_head(fixed(door(C)), O, _, 1) :- mouth(O), \+ key_item(C, O).
blocks_head(pipe(_), _, _, 1).
blocks_head(ground(_), _, _, 1). blocks_head(puddle(T), _, _, 1) :- terrain(T), T \== earth.   % (the snake keeps to bare earth)
blocks_head(fixed(imp(_, _)), _, _, 1).
blocks_head(fly(_, _, _), _, _, 1).
blocks_head(pp(_, _, _, _), _, _, 1).
blocks_head(ph(_, _, _, _, _), _, _, 1).
blocks_head(pj(_, _, _, _, _), _, _, 1).
blocks_head(rope(_, _, _, taut), _, _, 1).      % (taut rope bunches it)
blocks_head(rope(sheave, _, _, loose), _, _, 1).
blocks_head(fixed(K), _, S, Q) :- pushable(K), shove(S, Q0), Q is 1 - Q0.
blocks_head(me([_, Sh], _, B, _, _), _, S, Q) :- bites(S, Sh, B, Q0), Q is 1 - Q0.
% pushing and biting, as chances a beat: weaker in a short snake
shove(S, Q) :- head_count(S), ( short(S) -> short_shove(Q) ; long_shove(Q) ).
bite(S, Q) :- head_count(S), ( short(S) -> short_bite(Q) ; long_bite(Q) ).
% bites(S, Sh, B, Q): a bite tried and landing on a runner with Sh in its
% last slot and buff B (see "combat"), a beat. (Its footing is left out:
% the runner's terrain in the bite's key made its table four times as
% large, and the cold compile ran out of stack.)
bites(S, Sh, B, Q) :- bite(S, Qt), defense(Sh, B, earth, D), snake_attack(A), hit_chance(A, D, P), Q is Qt * P.
hd(I, go, S, O, Wh, Ghd0) + fixed(K) => hd(I, go, S, O, Wh, Ghd0) + fixed(imp(K, H)) @ R :- facing(I, H), dir(H), pushable(K), shove(S, Q), reset_clock(home), ahead(H, Q, R).
hd(I, go, S, O, Wh, Ghd0) + me([J, Sh], H, B, F, Tie) => hd(I, go, S, O, Wh, Ghd0) + me([J, Sh], H2, B, F, Tie) @ R :- facing(I, Hd), dir(Hd), bites(S, Sh, B, Q), bite_hp(N), hurt(B, H, N, H2), reset_clock(home), ahead(Hd, Q, R).
hd(I, go, S, _, _, Ghd0) + me([_, Sh], H, B, _, _) => hd(I, go, S, none, dry, Ghd0) + fixed(dead) @ R :- facing(I, Hd), dir(Hd), bites(S, Sh, B, Q), bite_hp(N), slain(B, H, N), remove(target), ahead(Hd, Q, R).
hd(I, stall, S, O, Wh, Ghd0) + X => hd(I, stall, S1, O, Wh, Ghd0) + X @ R :- dir(I), linear_top(L), S < L, S1 is S + 1, snake_beat(R).
hd(I, stall, S, O, Wh, Ghd0) + X => hd(I, stall, S2, O, Wh, Ghd0) + X @ R :- dir(I), doubled(S2), S is S2 // 2, snake_pace(P), R is P / (S - 1).
% stalls(X, O): what stops a head holding O
stalls(fixed(K), _) :- snake_wall(K).
stalls(fixed(door(C)), O) :- mouth(O), \+ key_item(C, O).
stalls(pipe(_), _). stalls(ground(_), _). stalls(puddle(T), _) :- terrain(T), T \== earth. stalls(fixed(imp(_, _)), _). stalls(fly(_, _, _), _).
stalls(me(_, _, _, _, _), _). stalls(pp(_, _, _, _), _).
stalls(ph(_, _, _, _, _), _). stalls(pj(_, _, _, _, _), _).
stalls(rope(_, _, _, _), _).
% (the same without pipes, for the lone head's turn below; each list is
% flat, so that the compiler unfolds it)
stalls_solid(fixed(K), _) :- snake_wall(K).
stalls_solid(fixed(door(C)), O) :- mouth(O), \+ key_item(C, O).
stalls_solid(fixed(imp(_, _)), _). stalls_solid(ground(_), _). stalls_solid(puddle(T), _) :- terrain(T), T \== earth. stalls_solid(fly(_, _, _), _).
stalls_solid(me(_, _, _, _, _), _). stalls_solid(pp(_, _, _, _), _).
stalls_solid(ph(_, _, _, _, _), _). stalls_solid(pj(_, _, _, _, _), _).
stalls_solid(rope(_, _, _, taut), _). stalls_solid(rope(sheave, _, _, loose), _).
snake_wall(wall). snake_wall(rock). snake_wall(dead). snake_wall(bars). snake_wall(wood). snake_wall(drain). snake_wall(lamp). snake_wall(sky(_)).
snake_wall(K) :- plant(K).
snake_wall(wire(_, _)). snake_wall(eye(_, _, _)).
snake_wall(K) :- pushable(K).
snake_wall(K) :- debris(K).
snake_wall(vent(_)).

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
lh(F, go, S, O, Glh0) + floor => lh(F, go, S, none, Glh0) + fly(O, F, N) @ R :- dir(F), object(O), throw_range(N), pressed(throw, R).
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
me([O|T], H, B, F, Tie) + sn(_, _, _, _, _, N, Gs) => me([O2|T], H, B, F, Tie) + Y @ R :- dir(F), weapon(O, _), struck(O, B, earth, hit, O2, Q), cut_leaves(N, Gs, Y), pressed(use, Q, R).
me([P|T], H, B, F, Tie) + sn(I, O, L, W, Pu, N1, Gsn1) => me([none|T], H, B, F, Tie) + sn(I, O, L, W, Pu, N1, Gsn1) @ R :- dir(F), weapon(P, _), struck(P, B, earth, miss, none, Q), pressed(use, Q, R).
me([P|T], H, B, F, Tie) + sn(I, O, L, W, Pu, N1, Gsn1) => me([P|T], H, B, F, Tie) + sn(I, O, L, W, Pu, N1, Gsn1) @ R :- dir(F), weapon(P, _), struck(P, B, earth, miss, P, Q), reset_clock(home), pressed(use, Q, R).
% struck(O, B, G, Res, O2, Q): a runner with buff B on terrain G attacking a snake with O
% in hand has result Res (hit or miss) and O2 left in hand (none: it
% broke), with chance Q
struck(O, B, G, Res, O2, Q) :- attack(O, B, G, A), snake_defense(D), hit_chance(A, D, P), fought(O, P, Res, O2, Q).
% lone_struck(O, Res, O2, Q): the same for a lone head holding O
lone_struck(O, Res, O2, Q) :- weapon(O, W), snake_attack(A0), A is A0 + W, snake_defense(D), hit_chance(A, D, P), fought(O, P, Res, O2, Q).
fought(O, P, hit, O, Q) :- breaks(O, K), Q is P * (1 - K).
fought(O, P, hit, none, Q) :- breaks(O, K), Q is P * K.
fought(O, P, miss, O, Q) :- breaks(O, K), Q is (1 - P) * (1 - K).
fought(O, P, miss, none, Q) :- breaks(O, K), Q is (1 - P) * K.
% (the weapon is named in the body, not the pattern: the compiler works
% out the runner's keys from one state per value of every field a pattern
% tests, and a slot named there would make that many times as many)
blade(pickaxe). blade(sword).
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
% a bomb lying next to fire goes off: a burst of plasma
fixed(obj(bomb)) + X => gas(plasma, earth) + X @ R :- dir(Dn), orth(Dn), igniter(X), ignite_rate(R).
fixed(fire(K)) + X => floor + X @ R :- dir(0), burns(K), beat(R).
igniter(m(_)). igniter(fixed(fire(_))). igniter(sn(_, _, _, burning, _, _, _)). igniter(gas(plasma, _)).
wet_segment(sn(_, _, _, wet, _, _, _)).
snake_head(hd(_, _, _, _, dry, _)). snake_head(lh(_, _, _, _, _)).   % (a wet head only steams)
burns(K) :- flammable(K).
burns(snake).
burns(rope).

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
% Two time bases follow a day of day_length/1 seconds: night, a square wave
% (1 by night, 0 by day, with short ramps at dusk and dawn, so that it is
% piecewise linear), and sun, a sinusoid peaking at noon and synchronized
% with it (night falls at a quarter to 1 and day breaks at three quarters,
% as the sun crosses its mean). Time enters only the rates.
%
% Light: the viewer's ambient level is a constant (ambient_light/1), so
% daylight comes in through windows instead: a sky cell, fixed(sky(P)), is
% a fixture in the rock that turns to day at dawn and to night at dusk
% (its rates follow the square wave) and gives a broad warm light by day.
% (An ambient level that follows a time function needs the viewer and the
% compiler; see spec/pipeline-next.md, "Compiler notes".)
%
% Plants: trees and bushes spread onto fertile ground next to them (bare
% earth, grass or mud; not paving) at rates that follow the sun: a little
% by night, most at noon. Mud grows into a bush now and then, as it dries
% to grass or earth. A blade (pick-axe or sword) cuts a tree into a stick,
% which can be picked up, and a bush into a herb, which can be pushed.
% Plants and herbs burn.
day_length(120).                            % seconds in a day
time_basis(night, T, periodic(T, D, [0-0, 0.24-0, 0.26-1, 0.74-1, 0.76-0])) :- day_length(D).
time_basis(sun, T, sinusoidal(T, D, 0)) :- day_length(D).
daypart(day). daypart(night).
plant(tree). plant(bush).
cutting(tree, obj(stick)). cutting(bush, herb).
fertile(floor). fertile(ground(grass)). fertile(ground(mud)).
dawn_rate(20).                              % a sky cell turning with the square wave, a second at full strength
grow(tree, 0.002, 0.01).                    % spreading onto a fertile neighbor, per bond: by night, and at noon
grow(bush, 0.004, 0.02).
mud_bush(0.003).                            % mud growing into a bush, a second
fixed(sky(night)) => fixed(sky(day)) @ R :- basis(night, N), dawn_rate(K), R = K - K * N.
fixed(sky(day)) => fixed(sky(night)) @ R :- basis(night, N), dawn_rate(K), R = K * N.
fixed(P) + X => fixed(P) + fixed(P) @ R :- dir(Dn), orth(Dn), plant(P), fertile(X), grow(P, Lo, Hi), basis(sun, S), R = Lo + (Hi - Lo) * S.
ground(mud) => fixed(bush) @ R :- mud_bush(R).

% --- wind, and shoved runners ---------------------------------------------------------
%
% Wind is a gas with a heading, gas(wind(D), _): it is born, dies and
% spreads as any gas does (gaseous/5), and drifts toward D at wind_drift/1,
% fast, so a puff from a fan, fixed(vent(wind(D))), streams downwind and
% thins out. It is not poisonous and does not burn. Now and then (gust/1
% per bond) it gives what is downwind of it an impulse toward D: a
% pushable object takes it as a push does (see "pushing"), and a loose
% unit of rope goes taut, a tension that travels along the rope as any
% does (see "rope").
%
% Runners are pushable (snakes are not). An untied runner that takes an
% impulse (from wind, a moving pushable object, or a strong runner walking
% into it) is shoved: it becomes a rider out of the pipes, pp(shove, Inv,
% HP, D), which goes one cell toward D on the pipe clock and lands there on
% foot, or lands where it is when something stops it (passing the impulse
% on to a pushable object it meets, and killed by spikes or a fire). Like
% any rider it carries its inventory and hit points, not its buff or a
% rope. An impulse passes from a pushable object to a runner with the
% chance passes/3 gives for a runner's mass (3).
mass(runner, 3).
wind_drift(12).                             % wind drifting downwind, per bond
gust(0.5).                                  % wind giving what is downwind an impulse, per bond
gas(wind(D), G) + floor => floor + gas(wind(D), G) @ R :- dir(D), wind_drift(R).
gas(wind(D), G) + fixed(K) => gas(wind(D), G) + fixed(imp(K, D)) @ R :- dir(D), pushable(K), gust(R).
gas(wind(D), G) + me(I, H, _, _, none) => gas(wind(D), G) + pp(shove, I, H, D) @ R :- dir(D), gust(R).
gas(wind(D), G) + rope(line, I, O, loose) => gas(wind(D), G) + rope(line, I, O, taut) @ R :- dir(D), gust(R).
% an impulse meets an untied runner, which takes it or not by mass
fixed(imp(K, D)) + me(I, H, B, F, none) => fixed(K) + pp(shove, I, H, D) @ R :- dir(D), passes(K, runner, Q), fast(F0), R is F0 * Q.
fixed(imp(K, D)) + me(I, H, B, F, none) => fixed(K) + me(I, H, B, F, none) @ R :- dir(D), passes(K, runner, Q), fast(F0), R is F0 * (1 - Q).
% a strong runner walking into an untied runner shoves it
me(I, H, B, _, Tie) + me(J, HJ, _, _, none) => me(I, H, B2, D, Tie) + pp(shove, J, HJ, D) @ R :- dir(D), strain(runner, B, B2, Q), reset_clock(home), arrow(D, Q, R).
% the shove: a cell on into bare ground or a thin gas, landing there; stopped
% by anything else, landing in place
pp(shove, I, H, D) + X => X + me(I, H, none, D, none) @ R :- dir(D), pace_into(X, _), swap, pipe_beat(R).
pp(shove, I, H, D) + fixed(J) => me(I, H, none, D, none) + fixed(imp(J, D)) @ R :- dir(D), passes(runner, J, Q), pipe_beat(B0), R is B0 * Q.
pp(shove, I, H, D) + fixed(J) => me(I, H, none, D, none) + fixed(J) @ R :- dir(D), passes(runner, J, Q), pipe_beat(B0), R is B0 * (1 - Q).
pp(shove, _, _, D) + X => fixed(dead) + X @ R :- dir(D), lethal(X, none), remove(source), pipe_beat(R).
pp(shove, I, H, D) + X => me(I, H, none, D, none) + X @ R :- dir(D), shove_stop(X), pipe_beat(R).
shove_stop(fixed(K)) :- solid(K).
shove_stop(fixed(K)) :- harmless_fixture(K).
shove_stop(puddle(_)). shove_stop(pipe(_)). shove_stop(m(_)). shove_stop(fly(_, _, _)). shove_stop(rope(_, _, _, _)).
shove_stop(me(_, _, _, _, _)). shove_stop(pp(_, _, _, _)). shove_stop(hd(_, _, _, _, _, _)). shove_stop(lh(_, _, _, _, _)).
shove_stop(sn(_, _, _, _, _, _, _)). shove_stop(ph(_, _, _, _, _)). shove_stop(pj(_, _, _, _, _)).
harmless_fixture(gem). harmless_fixture(door(_)). harmless_fixture(imp(_, _)).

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
% a fire arrow lights the flammable fixture it flies into (four times in
% five; otherwise it bounces) and sets off a bomb
pj(fire, go, A, 0, G) + fixed(K) => Y + fixed(fire(K)) @ V :- under(G, Y), dir(A), flammable(K), pj_speed(V0), V is 4 * V0.
pj(fire, go, A, 0, G) + fixed(obj(bomb)) => Y + gas(plasma, earth) @ V :- under(G, Y), dir(A), pj_speed(V0), V is 4 * V0.
% an arrow cuts the rope it flies into, and flies on (see "rope")
pj(Kr, go, A, 0, Gpj0) + rope(K, _, _, _) => pj(Kr, go, A, 0, Gpj0) + Y @ V :- ray_kind(Kr), dir(A), cut_rope(K, Y), pj_speed(V).
pj(bres, go, A, T, Gpj0) + rope(K, _, _, _) => pj(bres, go, A, T, Gpj0) + Y @ V :- dir(A), pj_turn(bres, T), cut_rope(K, Y), pj_speed(V).
% pj_wall(X): what a projectile bounces off, and what a stalled one sees
% as an obstacle: fixtures, puddles, pipes, snake segments and other
% projectiles. Next to anything else that is not floor (a player, a head,
% a flame it is not flying into) it waits, until the cell clears or it
% falls to the floor. (Listing every kind would cost about 15 cases per
% rule and direction instead of 5.)
pj_wall(fixed(K)) :- undirected(K). pj_wall(puddle(_)). pj_wall(pipe(_)). pj_wall(sn(_, _, _, _, _, _, _)). pj_wall(pj(_, _, _, _, _)).
% pj_seen(X): what a stalled projectile's looks take for an obstacle: the
% same, with every fixture (a directed wall too) one case, which keeps the
% looks' tables from keying on the fixture
pj_seen(fixed(_)). pj_seen(puddle(_)). pj_seen(pipe(_)). pj_seen(sn(_, _, _, _, _, _, _)). pj_seen(pj(_, _, _, _, _)).
turn8(D, K, E) :- direction(D), E is (D + K) mod 8.
% the fixtures without a direction (all but dw/2)
undirected(wall). undirected(rock). undirected(gem). undirected(spikes). undirected(dead).
undirected(bars). undirected(wood). undirected(drain). undirected(fire(_)). undirected(lamp). undirected(sky(_)).
undirected(K) :- plant(K).
undirected(obj(_)). undirected(door(_)). undirected(wire(_, _)). undirected(eye(_, _, _)).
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
% A coil of rope is an object (coil). A rope is a polymer on all 8
% directions, a chain of units rope(Kind, In, Out, Tension) joined
% by the bonds of the pair r: each unit's in port points at the unit behind
% it, toward the end that may be tied to an object, and its out port at the
% unit ahead, toward the runner. Kind is line (a unit inside the rope), end
% (a unit whose in port holds an object or whose out port holds a runner:
% neither points back, so these units keep still) or sheave (a pulley the
% rope is threaded through). Tension is loose or taut.
%
% The runner's fifth field is its tie: none, or the tension of one more
% unit of the rope, held in the runner itself (loose or taut). The rope's
% last unit points its out port at the runner; the runner has no port and
% does not know where its rope is.
%
% Tying: u with a coil in the first slot, facing anything, steps the runner
% back a cell (onto floor) and leaves a unit in the cell it left, its in
% port toward what the runner faced and its out port toward the runner,
% which is now tied (loose). A crate or a stone block there holds the rope
% (tieable/1); anything else lets go of it at once, and the rope has a
% free end. u with an empty first slot unties the runner, and the rope
% lets go of it.
%
% Walking: a tied runner leaves rope behind it, and only a loose one
% walks. A step lays a unit in the cell it leaves, its out port toward the
% runner and its in port null for the moment; the unit the step left
% behind still points its out port at that cell, and links to the new unit
% (sets its in port) at link_rate/1, far faster than anything else here.
% The new unit takes the runner's loose tension and the runner becomes
% taut, so each step adds one unit of extension, and a taut runner cannot
% step: it cannot make taut rope while a taut rope holds it. A taut runner
% with a coil in its first slot pays the coil out at once, which makes it
% loose: the coil is used up and the rope has one more loose unit, so with
% coils in hand each step adds a loose unit. A tied runner that walks into
% a pulley threads the rope through it, the same way: the two change places
% and the pulley joins the rope as a sheave. A tied runner opens no doors;
% entering a pipe or dying lets go of the rope.
%
% Tension: neighboring units swap their tensions at commute/1 (fast), and so
% do the last unit and the runner, so the extension wanders along the rope
% and a mostly loose rope pulls back little; it takes a while for the
% tension to even out. A taut unit uses up its extension in one of three
% ways:
%   - the last unit, when the runner holding it is taut, hauls the runner
%     back into its cell (haul/1) and is gone, the runner taking its tension;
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
% (a sheave's pulley does not burn). A pick-axe in hand cuts a unit (and is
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
threads(pulley, loose).                     % a runner tied loose threads a pulley it walks into
frail(line). frail(end).                    % units a snake breaks through, a blade or fire cuts
hauls(line). hauls(end).                    % units that haul, pull and snap (not sheaves)
cut_rope(line, floor). cut_rope(end, floor). cut_rope(sheave, fixed(pulley)).
frays(line, floor). frays(end, floor). frays(sheave, fixed(pulley)).
% what a runner treads on with a step that lays rope, and what it does to
% its buff
tread(floor, B, B) :- buff(B).
tread(ground(_), B, B) :- buff(B).
tread(gas(K, _), B, B) :- thin(K), buff(B).
tread(puddle(_), B, B1) :- doused(B, B1).
tread(fixed(gem), B, B) :- buff(B), gain(gems, 1).

% tying and untying
me([O|T], H, B, F, none) + X => rope(end, F, Bk, loose) + me([none|T], H, B, F, loose) @ R :- dir(Bk), back(F, Bk), O == coil, laid_on(X, _), swap, pressed(use, R).
me([O|T], H, B, F, Tie) + X => me([O|T], H, B, F, none) + X @ R :- dir(0), O == none, roped(Tie), pressed(use, R).
% a loose tied runner's step lays its loose unit and leaves it taut (a
% unit of extension); into a pulley, the unit laid is a sheave
me(I, H, B, _, loose) + X => rope(end, null, D, loose) + me(I, H2, B2, D, taut) @ R :- dir(D), tread(X, B, B1), swap, fate(B1, H, B2, H2, Q), arrow(D, Q, R).
me(I, H, B, _, loose) + fixed(pulley) => rope(sheave, null, D, loose) + me(I, H, B, D, taut) @ R :- dir(D), swap, arrow(D, R).

% g facing a unit inside a rope (a line unit) picks it up: the runner lets
% go of any rope it holds and steps into the unit's cell; the unit behind
% (at the in port), which points at that cell, holds the runner now (the
% cell it leaves is bare earth: reading its terrain here made the rule's
% table six times as large), which
% is tied with the unit's tension (untied if there was no unit behind);
% the unit ahead lets go of it; and a loose unit goes into the first empty
% slot as a coil (with no empty slot, or from a taut unit, there is none)
me(I, H, B, F, _) + rope(line, In, _, T) => floor + me(I2, H, B, F, Tie) @ R :- dir(F), gathered(I, T, I2), tied_to(In, T, Tie), swap, pressed(get, R).
gathered(I, loose, I2) :- inventory(I), stow(I, I2).
gathered(I, loose, I) :- inventory(I), \+ member(none, I).
gathered(I, taut, I) :- inventory(I).
stow([none|T], [coil|T]).
stow([X|T], [X|T2]) :- X \== none, stow(T, T2).
tied_to(null, T, none) :- tension(T).
tied_to(D, T, T) :- direction(D), tension(T).

% a laid unit links to the unit whose out port points at it (which is no
% longer an end, unless it holds an object, which the next rule settles)
rope(K, I, O, T) + rope(K2, null, O2, T2) => rope(K1, I, O, T) + rope(K2, Bk, O2, T2) @ R :- dir(O), back(O, Bk), O2 \== Bk, inside(K, K1), link_rate(R).
inside(line, line). inside(end, line). inside(sheave, sheave).
% a unit holding an object or a tied runner is an end
rope(line, I, O, T) + X => rope(end, I, O, T) + X @ R :- dir(O), holder(X), link_rate(R).
rope(line, I, O, T) + fixed(C) => rope(end, I, O, T) + fixed(C) @ R :- dir(I), tieable(C), link_rate(R).
holder(me(_, _, _, _, Tie)) :- roped(Tie).
% ports let go of what a partner leaves behind when it goes: an in port
% of floor, a snake's segment (a head broke through) or a fixture that
% holds no rope (fire, a skull, a pulley, an object being pushed away); an
% out port of floor, a snake's segment, any fixture, or a runner that is
% not tied; either of a unit that
% does not point back. (Only these: listing every kind of cell a port
% might be left pointing at made a case for each kind in each of the 8
% directions, some 500 cases in all. A port left pointing at anything
% else lets go when that cell becomes one of these, or when its unit
% moves.)
rope(K, I, O, T) + floor => rope(K, null, O, T) + floor @ R :- dir(I), let_go(R).
rope(K, I, O, T) + fixed(J) => rope(K, null, O, T) + fixed(J) @ R :- dir(I), \+ tieable(J), let_go(R).
rope(K, I, O, T) + sn(A, B, C, D, E, N1, Gsn1) => rope(K, null, O, T) + sn(A, B, C, D, E, N1, Gsn1) @ R :- dir(I), let_go(R).
rope(K, I, O, T) + rope(K2, I2, O2, T2) => rope(K, null, O, T) + rope(K2, I2, O2, T2) @ R :- dir(I), back(I, Bk), O2 \== Bk, let_go(R).
rope(K, I, O, T) + me(J, H, B, F, Tie) => rope(K, null, O, T) + me(J, H, B, F, Tie) @ R :- dir(I), let_go(R).   % (a runner that picked up the unit behind)
rope(K, I, O, T) + floor => rope(K, I, null, T) + floor @ R :- dir(O), let_go(R).
rope(K, I, O, T) + fixed(J) => rope(K, I, null, T) + fixed(J) @ R :- dir(O), let_go(R).
rope(K, I, O, T) + sn(A, B, C, D, E, N1, Gsn1) => rope(K, I, null, T) + sn(A, B, C, D, E, N1, Gsn1) @ R :- dir(O), let_go(R).
rope(K, I, O, T) + me(J, H, B, F, none) => rope(K, I, null, T) + me(J, H, B, F, none) @ R :- dir(O), let_go(R).
rope(K, I, O, T) + rope(K2, I2, O2, T2) => rope(K, I, null, T) + rope(K2, I2, O2, T2) @ R :- dir(O), I2 \== null, back(O, Bk), I2 \== Bk, let_go(R).

% a taut runner with a coil in its first slot pays it out at once: the
% coil is used up and the runner is loose, one more loose unit. (Written
% from the rope's side, which has no clock, so that it does not wait for
% the runner's beat; with the coil checked in the step itself, the step's
% tables keyed on the first slot as well as the hit points and buff.)
rope(K, I, O, T) + me([C|Rest], H, B, F, taut) => rope(K, I, O, T) + me([none|Rest], H, B, F, loose) @ R :- dir(O), C == coil, link_rate(R).
% tension swaps along the rope, and between the last unit and its runner
rope(K, I, O, T) + rope(K2, I2, O2, T2) => rope(K, I, O, T2) + rope(K2, I2, O2, T) @ R :- dir(O), back(O, I2), T \== T2, commute(R).
rope(K, I, O, T) + me(J, H, B, F, Tie) => rope(K, I, O, Tie) + me(J, H, B, F, T) @ R :- dir(O), roped(Tie), tension(T), T \== Tie, commute(R).

% a taut rope hauls its taut runner back, and pulls a tied crate or block
rope(K, I, O, T) + me(J, H, B, F, taut) => me(J, H, B, F, T) + floor @ R :- dir(O), hauls(K), tension(T), swap, haul(R).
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
fixed(eye(D, N, armed)) + me(I, H, B, F, Tie) => fixed(eye(D, N, seen)) + me(I, H, B, F, Tie) @ R :- dir(Dn), orth(Dn), N > 0, B \== invis, fast(R).
fixed(eye(D, N, seen)) + fixed(wire(E, off)) => fixed(eye(D, N1, spent)) + fixed(wire(E, on)) @ R :-
    dir(D), orth(E), N > 0, N1 is N - 1, fast(R).
fixed(eye(D, N, spent)) + floor => fixed(eye(D, N, armed)) + floor @ R :- dir(Dn), orth(Dn), orth(D), N > 0, fast(R).
fixed(wire(D, on)) + fixed(wire(E, off)) => fixed(wire(D, off)) + fixed(wire(E, on)) @ R :- dir(D), orth(E), fast(R).
fixed(wire(D, on)) + floor => fixed(wire(D, off)) + fixed(bars) @ R :- dir(D), fast(R).
fixed(wire(D, on)) + fixed(bars) => fixed(wire(D, off)) + floor @ R :- dir(D), fast(R).

% --- clocks ---------------------------------------------------------------------

clock(me(_, _, speed, _, _), 1000, M) :- pace(P), M is 0.5 / P.   % speed: twice the pace
clock(me(_, _, B, _, _), 1000, M) :- buff(B), B \== speed, pace(P), M is 1 / P.
clock(pp(_, _, _, _), 1000, M) :- pipe_pace(P), M is 1 / P.
clock(m(_), 1000, M) :- flame_pace(P), M is 1 / P.
clock(fixed(fire(_)), 10, M) :- burn_time(M).
clock(hd(_, _, _, _, _, _), 1000, T) :- snake_pace(P), T is 1 / P.
clock(lh(_, go, _, _, _), 1000, T) :- snake_pace(P), T is 1 / P.
clock(sn(null, _, _, _, _, _, _), 1000, T) :- snake_pace(P), T is 1 / P.   % the tail
clock(fixed(doom(_)), 10, T) :- doom_phase(T).
clock(ph(_, _, _, _, _), 1000, M) :- pipe_pace(P), M is 1 / P.

% --- drawing --------------------------------------------------------------------

hue(red, '#e5534b'). hue(blue, '#4a8af0'). hue(green, '#4ac060'). hue(yellow, '#f0d040').
item_icon(K, 'lorc/key', H) :- key_item(C, K), hue(C, H).
item_icon(strength, 'lorc/potion-ball', '#b77be0').
item_icon(health, 'lorc/heart-bottle', '#e5534b').
item_icon(fireres, 'lorc/bubbling-flask', '#ff8a3d').
item_icon(unknown, 'lorc/standing-potion', '#c8b060').
item_icon(food, 'delapouite/hot-meal', '#e5a04d').
item_icon(pickaxe, 'lorc/mining', '#d9a066').
item_icon(sword, 'lorc/broadsword', '#d0d8e0').
item_icon(stick, 'delapouite/wood-stick', '#a07040').
item_icon(torch, 'delapouite/torch', '#ffb050').
item_icon(shield, 'lorc/checked-shield', '#a0b0c8').
item_icon(water, 'delapouite/full-wood-bucket', '#5fb4f0').
item_icon(bucket, 'delapouite/empty-wood-bucket', '#b08a5a').
item_icon(match, 'lorc/match-tip', '#f2a65a').
item_icon(oil, 'lorc/fire-bottle', '#c0a030').
item_icon(bow, 'lorc/pocket-bow', '#d9b26a').
item_icon(quiver, 'delapouite/quiver', '#b0773f').
item_icon(firequiver, 'lorc/flaming-arrow', '#ff7040').
item_icon(bomb, 'lorc/unlit-bomb', '#808890').
item_icon(gold_scroll, 'lorc/scroll-unfurled', '#e0c060').
item_icon(silver_scroll, 'lorc/tied-scroll', '#c0c8d0').
item_icon(coil, 'delapouite/rope-coil', '#d0aa6a').
heavy_icon(barrel, 'delapouite/barrel', '#b0773f').
heavy_icon(crate, 'delapouite/wooden-crate', '#a0703a').
heavy_icon(block, 'lorc/stone-block', '#a8a39a').
heavy_icon(pulley, 'delapouite/pulley-hook', '#b8c0c8').
heavy_icon(herb, 'delapouite/herbs-bundle', '#7ac060').
fixture_icon(tree, 'lorc/oak', '#3f8a3a').
fixture_icon(bush, 'lorc/sprout', '#6ab04c').
fixture_icon(K, Ic, H) :- heavy_icon(K, Ic, H).
fixture_icon(wood, 'delapouite/packed-planks', '#b0773f').

color(fixed(wall), '#4a4440'). color(fixed(rock), '#2e2a26').
color(fixed(wire(_, off)), '#4a4440'). color(fixed(wire(_, on)), '#8a6d2a').
color(fixed(eye(_, _, _)), '#4a4440'). color(fixed(bars), '#3a3530').
color(fixed(door(C)), H) :- hue(C, H).
color(fixed(wood), '#4d3420'). color(fixed(fire(_)), '#5a2a10').
color(fixed(drain), '#4a4440'). color(puddle(_), '#1d3448').
color(fixed(sky(day)), '#8ab4d8'). color(fixed(sky(night)), '#0c1424').
color(ground(paved), '#3a3632'). color(ground(grass), '#1d3a1c'). color(ground(mud), '#3a2a18').
color(pipe(_), '#1d2a33'). color(pp(shove, _, _, _), '#17140f'). color(pp(_, _, _, _), '#1d2a33'). color(ph(_, _, _, _, _), '#1d2a33').
color(fixed(dead), '#4a1010').
color(fixed(dw(_, _)), '#2a2622').
% a doomed cell flickers bright red and near black, phase by phase
color(fixed(doom(N)), '#ff2a1a') :- N mod 2 =:= 0.
color(fixed(doom(_)), '#140404').
color(fixed(burst), '#ff6a3a').
color(sn(_, _, _, _, _, _, _), '#24502a'). color(hd(_, _, _, _, _, _), '#24502a'). color(lh(_, _, _, _, _), '#24502a').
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
slot_at(1, -0.3, 0.3). slot_at(2, 0.3, 0.3). slot_at(3, 0.3, -0.3).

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
icon(fixed(door(_)), 'delapouite/locked-door', [color('#1a1714')]).
icon(fixed(obj(O)), Ic, [color(H)]) :- item_icon(O, Ic, H).
icon(fly(O, _, _), Ic, [color(H), scale(0.6)]) :- item_icon(O, Ic, H).
icon(pipe(S), 'delapouite/plain-square', Opts) :- pipe_icon(S, Opts).
icon(pp(S, _, _, _), 'delapouite/plain-square', Opts) :- rider_shape(S, J), pipe_icon(J, Opts).
rider_shape(h, h). rider_shape(v, v). rider_shape(j, j). rider_shape(jl, j). rider_shape(jb, j).
icon(pp(_, _, _, _), 'delapouite/person', [color('#7fe0ff'), scale(0.7)]).
icon(pp(_, _, _, D), Ic, Opts) :- pointer(D, '#7fe0ff', Ic, Opts).
icon(m(_), 'lorc/fire-bowl', [color('#ff8a3d')]).
icon(m(D), Ic, Opts) :- pointer(D, '#ffd27f', Ic, Opts).
% the runner: tinted by its buff or debuff (faint when invisible), with
% its hit points as pips along the top. (The compiler works out a
% character's keys from one state for each combination of the fields its
% icons read: hit points, buff and facing make 256, and the objects held
% would make that 92,416, more than it can enumerate, so they are not
% drawn on the runner.)
body_hue(none, '#7fe0ff'). body_hue(strength, '#c8a0ff'). body_hue(fireres, '#ffb070').
body_hue(berserk, '#ff7070'). body_hue(invis, '#26343c'). body_hue(poisoned, '#9ad04a').
body_hue(speed, '#f0f070'). body_hue(burning, '#ff6a2a').
icon(me(_, _, B, _, _), 'delapouite/person', [color(C)]) :- body_hue(B, C).
icon(me(_, _, B, F, _), Ic, Opts) :- body_hue(B, C), pointer(F, C, Ic, Opts).
% a knot at the runner's shoulder when it is tied, red when taut
tie_hue(loose, '#d0aa6a'). tie_hue(taut, '#ff7a4a').
icon(me(_, _, _, _, Tie), 'delapouite/knot', [color(C), scale(0.4), at(-0.3, 0.3)]) :- tie_hue(Tie, C).
icon(me(_, H, _, _, _), 'delapouite/plain-circle', [color('#e5534b'), scale(0.1), at(X, -0.44)]) :- between(1, H, K), X is -0.42 + 0.12 * (K - 1).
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
pj_hue(fire, _, '#ff7040').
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
% that flickers hard; a burning snake segment glows like fire. Snake
% segments glow pale blue a cell around, and a snake's head bluish white two
% cells around (one when the snake is short, see "snake senses"). Walls and rock glow a very faint green. (There is no torch
% object yet; when there is, it gets a flickering light here.)
ambient_light(0.25).
light(fixed(lamp), 3, '#ffd890', flicker(0.06, 0.6)).
light(fixed(sky(day)), 6, '#fff4d8').
light(fixed(fire(_)), 3, '#ff4a20', flicker(0.45, 0.15)).
light(m(_), 3, '#ff5a20', flicker(0.45, 0.15)).
light(pj(fire, _, _, _, _), 2, '#ff7a30', flicker(0.45, 0.15)).
light(fixed(obj(torch)), 2, '#ffb060', flicker(0.3, 0.2)).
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

% --- game layer -----------------------------------------------------------------

character(runner, me(I, H, none, 6, none)) :- empty_inventory(I), max_hp(H).
character(snake, lh(0, go, S, none, earth)) :- start_length(S).
spawn(runner, X, Y) :- rows(Rows), find_in_rows(Rows, '@', X, Y).
spawn(snake, X, Y) :- rows(Rows), find_in_rows(Rows, '&', X, Y).
view(me(_, _, _, _, _), 9). view(pp(_, _, _, _), 9).
view(hd(_, _, _, _, _, _), 9). view(lh(_, _, _, _, _), 9). view(ph(_, _, _, _, _), 9).

meter(gems, stock(0, 0, 999)).
meter(left, count(fixed(gem))).
show(gems, number(2), 'GEMS', top_left).
show(left, number(2), 'LEFT', top_right).

happen(inf, world(won), 20) :- count_type(fixed(gem), 0), finish('Every gem collected').
happen(inf, terminal(lost), 20) :- self(T), removed(T), finish('You died').

% --- the level ------------------------------------------------------------------
%
% Start in the room at the top left. Drink a potion (g to pick it up, u to
% drink) and push the crate east out of the gap into the hall. Douse the
% flame with the bucket, or dodge it, and fetch the key. The red door leads
% to the vault, whose eye shuts the gate behind you when you take the gem
% under it. The vault's only other way out is the pipe in its floor, which
% runs down, turns west at its first junction, and turns left into the
% chamber below at the second. Walk back into the pipe from the chamber:
% at the second junction it turns west, and at the third right, up out of
% the spike pit into the start room. The pick-axe opens the gem pocket in
% the start room's wall; there is only one, and spent on another wall it
% leaves that gem out of reach (a match can burn the wooden wall above it
% instead). The pipe below the start room is laid the wrong way at its top,
% so walking down into it needs the second pick-axe, by the bow, first.
% tests/test_pipeline.mjs plays this route through to the last gem.
%
% The rest is there to play with and lies off that route: a bow and a
% quiver, a match and a stone block in the start room; a lamp in the wall
% between the start room and the hall, castle walls along the hall's east
% side (and its inner corner), a puddle on its floor, which puts the
% flame out if it walks in, and a vent of fumes in its south wall, which
% the flame may set off; an empty bucket, a barrel, a drain, a health
% potion, a shield and a lamp in the vault; food and a lamp in the
% chamber; a pulley and a coil of rope at the foot of the hall, and a sword
% at its head.

include('../lib/rows.pl').   % draw_rows/1, find_in_rows/4
world_size(24, 19).
begin :- rows(Rows), draw_rows(Rows).

rows(['RRRRRRRRRRRR^RRRRRRRRRRR',
      'R@   m W# t z:::##v<<<ER',
      'R p   #*#   x    D    *R',
      'Ry  x  ##  *    [#  Y  R',
      'R w     B   k   [#   h R',
      'Rq      #       [# *  UR',
      'R  b xp L x  *  [#u   LR',
      'RSa     #   M"";[###|d#R',
      'R &   o #P c  ~ [###|##R',
      'R###=######f####JRRR|##R',
      'Rxxx|xxxRRRRRRRRRRRR|RRR',
      'Rxxx|xxxRRRRRRRRRRRR|RRR',
      'Rxxx|xxxRRRRRRRRRRRR|RRR',
      'RRRR+=======+=======+RRR',
      'RRRRRRRRRRRR|RRRRRRRRRRR',
      'RRRRRRRRRRRR|RRRRRRRRRRR',
      'RRRRRRRRRRo  *nRRRRRRRRR',
      'RRRRRRRRRR *  LRRRRRRRRR',
      'RRRRRRRRRRRRRRRRRRRRRRRR']).
legend('R', fixed(rock)).
legend('#', fixed(wall)).
legend(' ', floor).
legend('@', floor).                     % where the runner starts
legend('&', floor).                     % where the snake starts
legend('*', fixed(gem)).
legend(o, fixed(obj(food))).
legend(x, fixed(spikes)).
legend('B', fixed(crate)).
legend(p, fixed(obj(strength))).
legend(k, fixed(obj(red_key))).
legend(w, fixed(obj(pickaxe))).        % a second pick-axe, to turn the pipe below
legend(a, fixed(obj(pickaxe))).
legend(b, fixed(obj(water))).
legend('D', fixed(door(red))).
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
legend(m, fixed(obj(match))).
legend(u, fixed(obj(bucket))).
legend(h, fixed(obj(health))).
legend('[', fixed(dw(outer, 4))).        % castle walls facing west, into the hall
legend('J', fixed(dw(inner, 5))).        % and the hall's inner corner, facing north-west
legend(f, fixed(vent(fumes))).           % a vent puffing fumes into the hall, where the flame may set them off
legend(c, fixed(obj(coil))).             % a coil of rope, and a pulley to thread it through
legend('P', fixed(pulley)).
legend(z, fixed(obj(sword))).            % a sword in the hall and a stick in the vault
legend('Y', fixed(obj(stick))).
legend(':', ground(paved)).              % paving at the head of the hall, grass and mud by its puddle
legend('"', ground(grass)).
legend(';', ground(mud)).
legend(t, fixed(tree)).                  % a tree at the head of the hall, a bush in the chamber,
legend(n, fixed(bush)).
legend('^', fixed(sky(day))).            % and a window to the sky above the hall
