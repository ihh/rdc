% Pipeline: a port of the BBC Micro game to local reactions. Collect every
% gem in a maze of rooms and pipes. Walking into spikes, a flame or a fire
% kills you. Flames wander the halls; a flame that walks into you kills you
% too. Two characters can play: the runner of the original, and a snake
% (spec/pipeline-snake.md).
%
% Everything below is a reaction between a cell and one neighbor. No rule
% reaches further than the two cells it rewrites, and nothing teleports:
% pipes do the transporting, wires carry the traps' signals, and the
% player's inventory travels in the player's own state.
%
% --- the player ------------------------------------------------------------
%
% On foot the player is me(Inv, Pushes, Face). Inv is a list of
% inv_size/1 slots, each holding an object or none; Pushes counts the crate
% pushes a strength potion has left; Face is the direction the player last
% moved or tried to move. The player runs on a clock of pace/1 beats a
% second and acts at most once a beat: the arrows step (or turn the player
% to face whatever blocks the way), g rotates the inventory with the cell in
% front, t throws the first object forward, u uses it.
%
% g (get/drop) takes the cell in front and the slots as one list, the cell
% first, and rotates it by one: the object in front (none for bare floor)
% goes into the first slot, every slot moves down one, and the object in the
% last slot is put down in front. With one slot this swaps what you hold
% with what lies in front of you. With bare floor in front and an empty last
% slot it just rotates the inventory, which brings the next object to the
% first slot, ready to throw or use.
%
% The objects are keys (one per color), strength potions, wrenches,
% pick-axes, full and empty buckets, and matches, object/1 below. A potion
% gives potion_pushes/1 crate pushes; the count is kept low because every
% value multiplies the player's states, so the level offers several
% potions instead. A wrench turns a straight pipe segment in front from
% horizontal to vertical or back. A pick-axe breaks the wall (or wooden
% wall) in front into floor; the outer rock does not break. A full bucket
% puts out the flame or fire in front and becomes an empty bucket; an empty
% bucket fills from a puddle or a drain. A match lights the flammable
% fixture in front, or starts a flame on bare floor. A key is not used with
% u: a door opens when you walk into it holding its key (in any slot), and
% the key is used up. Wrenches, pick-axes and matches are used up when they
% work; buckets are kept.
%
% Some uses fail. odds/2 gives the chance a use works: a match fails 3 times
% in 10 and is used up all the same, a pick-axe 2 in 10 and a wrench 1 in
% 10, both kept. The two outcomes are two reactions at the key's rate times
% each chance. A kept object that fails leaves the player fumbling,
% fumble(Inv, Pushes, Face), which turns back into me at once; the change
% of state is what makes a failure cost the beat, since an outcome that
% changed nothing would not count as an event at all.
%
% A thrown object flies forward from the cell in front of you, up to
% throw_range/1 cells, and lands where it stops: at the end of its range or
% in front of the first obstacle. It is then used on the cell in front of
% it, in its direction of flight, when that cell is something it acts on,
% with the same odds: a bucket lands as what it became, a used-up object is
% gone, and a kept object that failed lies there. Otherwise it lies on the
% floor where it landed, to be picked up again.
%
% A push gives the crate an impulse (as in pusher.pl); the crate moves if
% the cell beyond is floor, and the player follows it. Each push that moves
% the crate costs one of the potion's pushes, and the rest wear off when
% the player enters a pipe. There are three pushable objects of different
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
% pp(S, T, Inv, D): segment S holding the player in traversal state T,
% carrying Inv, heading D. The player keeps its inventory but no pushes,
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
% Wooden walls, crates and barrels are flammable. A flame or a burning
% fixture next to one sets it alight, fire(K) for a burning K; it burns for
% burn_time/1 seconds or so (its clock, gamma shape 10), lighting its
% flammable neighbors, and burns out to floor, which opens a way through.
% A full bucket puts it out and leaves the fixture as it was.
%
% A puddle is water on the floor. Walking into one splashes it away. A
% drain is a wall cell that soaks up the puddles next to it and puts new
% ones down on the floor next to it now and then, so water comes and goes
% near drains, and an empty bucket fills at a drain or a puddle.
%
% --- the snake -------------------------------------------------------------
%
% The second character is a snake, built as in snake.pl: a chain of cells,
% each pointing to the next segment toward the head, with no check that
% neighbors agree. Its head is hd(Gait, D, S, O, W): heading D, a stored
% length S, the one object O it carries, and W, wet while it stands in a
% puddle. The body cells are sn(body(D, W, Meal)) and the last is
% sn(tail(D, N, W)), N a meal still to digest. Head and tail run on clocks
% of the same pace, so the head steps a cell a beat and the tail contracts
% a cell a beat.
%
% A moving head steps forward on its own; a side arrow turns it. It picks
% up an object by stepping onto it with nothing in its mouth, scores gems,
% opens a door with its key, and is wet after stepping into a puddle, so
% the cell it leaves next is a wet segment. Its own body, another snake,
% spikes, a flame or a fire kill it. Anything else in its way stalls it: the
% head is bunched and stays put, its tail contracting a cell a beat, and it
% counts the beats into S, which starts at 0: one a beat up to 2^N = 16
% (bunch_n/1), then doubling at a rate of 1/(S - 1) beats (on average S
% beats, an approximate counter) up to 2^(N+K) = 64 (bunch_k/1). The tail
% removes a cell a beat while the head counts one, so S tracks the length
% absorbed with no signal from tail to head, and a snake longer than 64
% loses the rest. When the tail contracts into the bunched head the snake
% is a lone head, one cell holding S and its object.
%
% A lone head steps the way of any arrow, and turns to face what blocks it.
% Only a lone head enters a pipe (a moving head stalls at one), and it
% rides the pipe as a single cell, coming out as a lone head again, wet if
% it comes out into a puddle.
% Its first step with S > 0 leaves the tail behind it and makes it a moving
% head that pays S out: each step lays a fed body cell, which the tail
% digests by skipping a beat, so the snake grows a cell a step until S is
% spent. In the doubling range S halves with chance 2/S a step, so the
% units paid out average S. Only a lone head throws (t) and uses (u) its
% object, as the runner does; a kept object that fails leaves it fumbling
% for the beat. The snake starts as a lone head holding start_length/1
% units.
%
% A snake burns like a slow fuse. A flame that walks into a dry tail sets it
% burning, sn(burning(D)). A burning segment burns out after a beat, to ash
% (fixed(ash)) and then floor, and sets the segment it points to burning,
% so the fire runs along the body toward the head, a segment a beat. A wet
% segment stops it there and, dry again, is the tail of what is left. The
% fire kills the head it reaches, unless the head is wet, which leaves it a
% lone head. A burning segment lights the flammable fixtures beside it, and
% a full bucket puts one out, leaving it the tail.
%
% --- fixtures, and the size of the tables ------------------------------------
%
% Everything that stays where it is until something acts on it (walls,
% gems, spikes, crates, doors, objects lying on the floor, eyes, wires,
% drains and burning fixtures) is a fixture, fixed(K). The grouping is for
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
% level and no lives. The level has none of the matches, buckets, wooden
% walls, barrels, stone blocks or drains yet; the level generator (the last
% step of spec/pipeline-snake.md) is to place them. A burning fixture does
% not light a snake (only a flame walking into its tail does), and a head
% that rides a pipe comes out dry unless it comes out into a puddle.

world(vn).                                  % directions 0 east, 1 south, 2 west, 3 north (y down)

% --- parameters -------------------------------------------------------------

inv_size(2).                                % inventory slots
key_color(red).                                % one key and door per color
object(key(C)) :- key_color(C).
object(potion).
object(wrench).
object(pickaxe).
object(water).                              % a full bucket
object(bucket).                             % an empty one
object(match).
potion_pushes(2).                           % crate pushes a potion gives
eye_pulses(2).                              % the most pulses an eye can hold
throw_range(3).                             % cells a thrown object can fly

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
flammable(wood). flammable(crate). flammable(barrel).
ignite_rate(6.0).                           % a flame or a fire lighting a flammable neighbor, per bond
burn_time(2.0).                             % mean seconds a fixture burns
drain_fill(0.1).                            % a drain putting a puddle on a floor neighbor, per bond
drain_soak(0.1).                            % a drain soaking up a neighboring puddle, per bond

% the snake
snake_pace(6).                              % the snake's steps a second
snake_beat(R) :- snake_pace(P), R is 100 * P.
bunch_n(4).                                 % stored length counts one a beat up to 2^4 = 16,
bunch_k(2).                                 % then doubles twice, to 2^6 = 64
start_length(3).                            % what a new snake has stored

% pushing: masses, and the floor's friction
pushable(barrel). pushable(crate). pushable(block).
mass(barrel, 1). mass(crate, 2). mass(block, 4).
friction(0.1).

% the chance that a use works; a failure still costs the beat
odds(match, 0.7).                           % a match that fails is used up all the same
odds(pickaxe, 0.8).                         % a pick-axe or wrench that fails is kept
odds(wrench, 0.9).
odds(water, 1).
odds(bucket, 1).
failed(match, none).                        % what is left in hand after a failure
failed(pickaxe, pickaxe).
failed(wrench, wrench).

% --- states -------------------------------------------------------------------

cell(floor).
cell(puddle).                                          % water on the floor
cell(fixed(K)) :- fixture(K).
cell(pipe(S)) :- segment(S).
cell(imp(K, D)) :- pushable(K), direction(D).          % a crate, barrel or block pushed toward D
cell(m(D)) :- direction(D).                            % a flame heading D
cell(fly(O, D, N)) :- object(O), direction(D), throw_range(K), between(1, K, N).
cell(me(I, P, F)) :- inventory(I), pushes(P), direction(F).
cell(wait(I, P, D)) :- inventory(I), potion_pushes(K), between(1, K, P), direction(D).
cell(fumble(I, P, F)) :- inventory(I), pushes(P), direction(F).
cell(pp(S, T, I, D)) :- traversal(S, T), inventory(I), direction(D).
cell(hd(M, D, S, O, W)) :- gait(M), direction(D), stored(S), slot(O), wetness(W).   % the snake's head
cell(sn(B)) :- segment_state(B).                       % the rest of a snake
cell(ph(S, T, Z, O, D)) :- traversal(S, T), stored(Z), slot(O), direction(D).   % a lone head in a pipe

fixture(wall). fixture(rock). fixture(gem). fixture(spikes).
fixture(dead). fixture(bars). fixture(wood). fixture(drain). fixture(ash).
fixture(K) :- pushable(K).
fixture(fire(K)) :- flammable(K).                      % a burning fixture
fixture(obj(O)) :- object(O).                          % an object lying on the floor
fixture(door(C)) :- key_color(C).
fixture(wire(D, S)) :- direction(D), pulse(S).
fixture(eye(D, N, Ph)) :- direction(D), eye_pulses(K), between(0, K, N), phase(Ph).

segment(h). segment(v). segment(j).
traversal(h, entered). traversal(v, entered).
traversal(j, entered). traversal(j, left_tried). traversal(j, both_tried).
pulse(off). pulse(on).
phase(armed). phase(seen). phase(spent).
pushes(P) :- potion_pushes(K), between(0, K, P).
gait(moving). gait(bunched). gait(lone). gait(fumbled).
wetness(dry). wetness(wet).
segment_state(body(D, W, M)) :- direction(D), wetness(W), meal(M).
segment_state(tail(D, N, W)) :- direction(D), between(0, 1, N), wetness(W).
segment_state(burning(D)) :- direction(D).
meal(plain). meal(fed).
% the snake's stored length: 0 to 2^N one at a time, then 2^(N+1) to
% 2^(N+K) by doubling
stored(S) :- linear_top(L), between(0, L, S).
stored(S) :- doubled(S).
linear_top(L) :- bunch_n(N), L is 2 ^ N.
doubled(S) :- bunch_n(N), bunch_k(K), between(1, K, J), S is 2 ^ (N + J).

% an inventory: inv_size/1 slots, each an object or none
inventory(I) :- inv_size(K), slots(K, I).
slots(0, []).
slots(K, [S|T]) :- K > 0, slot(S), K1 is K - 1, slots(K1, T).
slot(none).
slot(O) :- object(O).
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

% kinds of neighbor, by pattern (see "fixtures" above)
harmless(imp(_, _)). harmless(fly(_, _, _)).           % moving, but not a flame
harmless(me(_, _, _)). harmless(wait(_, _, _)). harmless(fumble(_, _, _)). harmless(pp(_, _, _, _)).
harmless(hd(_, _, _, _, _)). harmless(sn(_)). harmless(ph(_, _, _, _, _)).
lethal(fixed(spikes)). lethal(fixed(fire(_))). lethal(m(_)).   % what kills the player who walks in

% --- directions ---------------------------------------------------------------

key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
left(D, L) :- is_next_dir(L, D).            % directions run clockwise
right(D, R) :- is_next_dir(D, R).
back(D, B) :- is_opposite(B, D).
horizontal(0). horizontal(2).
vertical(1). vertical(3).
aligned(h, D) :- horizontal(D).
aligned(v, D) :- vertical(D).
enters(S, D) :- aligned(S, D).              % from floor: along a straight segment's axis
enters(j, D) :- direction(D).               % or into a junction from any side

% --- walking ------------------------------------------------------------------

% Each arrow is read by the clauses below on the bond in its direction, at
% the player's beat rate.
arrow(D, R) :- key_dir(K, D), beat(B), key(K, G), R = B * G.

me(I, P, _) + floor => floor + me(I, P, D) @ R :- dir(D), swap, arrow(D, R).
me(I, P, _) + puddle => floor + me(I, P, D) @ R :- dir(D), swap, arrow(D, R).
me(I, P, _) + fixed(gem) => floor + me(I, P, D) @ R :- dir(D), swap, gain(gems, 1), arrow(D, R).
me(I, P, _) + pipe(S) => floor + pp(S, entered, I, D) @ R :- dir(D), enters(S, D), swap, lose_pushes(P), arrow(D, R).
me(I, P, _) + fixed(door(C)) => floor + me(I2, P, D) @ R :- dir(D), take(key(C), I, I2), swap, arrow(D, R).
me(I, P, _) + fixed(K) => wait(I, P, D) + imp(K, D) @ R :- dir(D), pushable(K), P > 0, arrow(D, R).
me(_, _, _) + X => fixed(dead) + X @ R :- dir(D), lethal(X), remove(source), arrow(D, R).
% blocked: turn to face the obstacle
me(I, P, F) + pipe(S) => me(I, P, D) + pipe(S) @ R :- dir(D), F \== D, \+ enters(S, D), arrow(D, R).
me(I, P, F) + fixed(door(C)) => me(I, P, D) + fixed(door(C)) @ R :- dir(D), F \== D, \+ member(key(C), I), arrow(D, R).
me(I, 0, F) + fixed(K) => me(I, 0, D) + fixed(K) @ R :- dir(D), F \== D, pushable(K), arrow(D, R).
me(I, P, F) + fixed(K) => me(I, P, D) + fixed(K) @ R :- dir(D), F \== D, solid(K), arrow(D, R).
me(I, P, F) + X => me(I, P, D) + X @ R :- dir(D), F \== D, harmless(X), arrow(D, R).
solid(wall). solid(rock). solid(dead). solid(bars). solid(obj(_)). solid(wire(_, _)). solid(eye(_, _, _)).
solid(wood). solid(drain). solid(ash).

lose_pushes(P) :- ( P > 0 -> N is -P, gain(strength, N) ; true ).

% --- the inventory: get/drop, throw, use ----------------------------------------

key_code(get, g). key_code(throw, t). key_code(use, u).
key_repeat(get, inf, inf). key_repeat(throw, inf, inf). key_repeat(use, inf, inf).
pressed(K, R) :- beat(B), key(K, G), R = B * G.
% the key's rate times the chance Q of one outcome
pressed(K, Q, R) :- beat(B), key(K, G), BQ is B * Q, R = BQ * G.

% g: rotate [front | slots] by one; the front is bare floor (none) or an object
me(I, P, F) + floor => me(I2, P, F) + Y @ R :- dir(F), split_last([none|I], I2, Out), lying(Y, Out), I2 \== I, pressed(get, R).
me(I, P, F) + fixed(obj(O)) => me(I2, P, F) + Y @ R :- dir(F), split_last([O|I], I2, Out), lying(Y, Out), pressed(get, R).
lying(floor, none).
lying(fixed(obj(O)), O) :- object(O).

% t: the first object flies off from the cell in front
me([O|T], P, F) + floor => me(I2, P, F) + fly(O, F, N) @ R :- dir(F), object(O), snoc(T, none, I2), throw_range(N), pressed(throw, R).

% u: drink the potion in the first slot, or use the first object on the cell
% in front. A use works with the object's odds/2; a failure is used up or
% kept as failed/2 says, and a kept one leaves the player fumbling.
me([potion|T], P, F) + X => me(I2, P2, F) + X @ R :- dir(F), snoc(T, none, I2), potion_pushes(P2), N is P2 - P, gain(strength, N), pressed(use, R).
me([O|T], P, F) + X => me(I2, P, F) + Y @ R :- dir(F), works(O, F, X, Y, L), in_hand(L, T, I2), odds(O, Q), pressed(use, Q, R).
me([O|T], P, F) + X => me(I2, P, F) + X @ R :- dir(F), acts_on(O, X), failed(O, none), snoc(T, none, I2), odds(O, Q), Q1 is 1 - Q, pressed(use, Q1, R).
me([O|T], P, F) + X => fumble([O|T], P, F) + X @ R :- dir(F), acts_on(O, X), failed(O, O), odds(O, Q), Q1 is 1 - Q, pressed(use, Q1, R).
fumble(I, P, F) + X => me(I, P, F) + X @ R :- dir(F), fast(R).
% what is left in the first slot after a use: the object it became, or the
% next object moved up when it was used up
in_hand(none, T, I) :- snoc(T, none, I).
in_hand(L, T, [L|T]) :- object(L).

% works(O, F, X, Y, L): O used facing F turns X into Y and becomes L (none:
% used up). A wrench turns a straight pipe, a pick-axe breaks a wall, a full
% bucket puts out a flame or a fire and is then empty, an empty bucket fills
% from a puddle or a drain, and a match lights a flammable fixture, or a
% flame heading F on bare floor. A full bucket also puts out a burning
% snake segment, which is then the snake's tail.
works(wrench, _, pipe(h), pipe(v), none).
works(wrench, _, pipe(v), pipe(h), none).
works(pickaxe, _, fixed(wall), floor, none).
works(pickaxe, _, fixed(wood), floor, none).
works(water, _, m(D), floor, bucket) :- direction(D).
works(water, _, fixed(fire(K)), fixed(K), bucket) :- flammable(K).
works(bucket, _, puddle, floor, water).
works(bucket, _, fixed(drain), fixed(drain), water).
works(match, _, fixed(K), fixed(fire(K)), none) :- flammable(K).
works(match, F, floor, m(F), none) :- direction(F).
works(water, _, sn(burning(D)), sn(tail(D, 0, dry)), bucket) :- direction(D).
acts_on(O, X) :- works(O, _, X, _, _).

% --- pushing --------------------------------------------------------------------

% A pushed crate, barrel or block carries the impulse imp(K, D) and moves if
% the cell beyond is floor (or a puddle, which it splashes away). A
% pushable object ahead takes the impulse on with chance passes/3, and with
% the rest of the chance it fizzles. Anything else stops it. The player
% follows into the gap (one push spent), or stays.
imp(K, D) + floor => floor + fixed(K) @ R :- dir(D), fast(R).
imp(K, D) + puddle => floor + fixed(K) @ R :- dir(D), fast(R).
imp(K, D) + fixed(J) => fixed(K) + imp(J, D) @ R :- dir(D), passes(K, J, Q), fast(F), R is F * Q.
imp(K, D) + fixed(J) => fixed(K) + fixed(J) @ R :- dir(D), passes(K, J, Q), fast(F), R is F * (1 - Q).
imp(K, D) + fixed(J) => fixed(K) + fixed(J) @ R :- dir(D), pushable(K), immovable(J), fast(R).
imp(K, D) + X => fixed(K) + X @ R :- dir(D), pushable(K), halts(X), fast(R).
% the share of velocity an elastic collision passes from mass M1 to M2,
% at most all of it, less the friction
passes(K, J, Q) :- mass(K, M1), mass(J, M2), friction(Mu), Q is min(1, 2 * M1 / (M1 + M2)) * (1 - Mu).
immovable(wall). immovable(rock). immovable(gem). immovable(spikes). immovable(dead).
immovable(bars). immovable(wood). immovable(drain). immovable(fire(_)). immovable(obj(_)). immovable(ash).
immovable(door(_)). immovable(wire(_, _)). immovable(eye(_, _, _)).
halts(pipe(_)). halts(imp(_, _)). halts(m(_)). halts(fly(_, _, _)).
halts(me(_, _, _)). halts(wait(_, _, _)). halts(fumble(_, _, _)). halts(pp(_, _, _, _)).
halts(hd(_, _, _, _, _)). halts(sn(_)). halts(ph(_, _, _, _, _)).
wait(I, P, D) + floor => floor + me(I, P1, D) @ R :- dir(D), P1 is P - 1, swap, gain(strength, -1), fast(R).
wait(I, P, D) + X => me(I, P, D) + X @ R :- dir(D), stays(X), fast(R).
stays(fixed(_)). stays(pipe(_)). stays(m(_)). stays(fly(_, _, _)). stays(puddle).   % occupied, but no impulse
stays(me(_, _, _)). stays(wait(_, _, _)). stays(fumble(_, _, _)). stays(pp(_, _, _, _)).
stays(hd(_, _, _, _, _)). stays(sn(_)). stays(ph(_, _, _, _, _)).

% --- thrown objects -------------------------------------------------------------

% fly on over floor while the range lasts; land at the end of the range or
% before an obstacle; an object that lands before something it acts on is
% used on it, with its odds: it works and is gone or lies there as what it
% became, or it fails and is gone or lies there unchanged
fly(O, D, N) + floor => floor + fly(O, D, N1) @ R :- dir(D), N > 1, N1 is N - 1, fast(R).
fly(O, D, 1) + floor => fixed(obj(O)) + floor @ R :- dir(D), fast(R).
fly(O, D, _) + X => Z + Y @ R :- dir(D), still(X), works(O, D, X, Y, L), lying(Z, L), odds(O, Q), fast(F), R is F * Q.
fly(O, D, _) + X => Z + X @ R :- dir(D), still(X), acts_on(O, X), failed(O, L), lying(Z, L), odds(O, Q), fast(F), R is F * (1 - Q).
fly(O, D, _) + X => fixed(obj(O)) + X @ R :- dir(D), still(X), \+ acts_on(O, X), fast(R).
fly(O, D, _) + X => fixed(obj(O)) + X @ R :- dir(D), harmless(X), fast(R).
still(fixed(_)). still(pipe(_)). still(m(_)). still(puddle).   % what an object can act on, and the rest of its kinds

% --- pipes ----------------------------------------------------------------------

straight(h). straight(v).

% Two kinds of rider share the pipes: the runner, pp(S, T, Inv, D), and a
% lone snake's head, ph(S, T, Len, O, D), carrying its stored length and
% its object. Their rules are the same, written once for each.
% out(L, D, X, C): carrying L, a rider heading D leaves the pipe into X
% (floor, a puddle or a gem) as C: the runner on foot with no pushes, or a
% lone head, wet from a puddle
out(runner(I), D, X, me(I, 0, D)) :- landing(X, _).
out(snake(Z, O), D, X, hd(lone, D, Z, O, W)) :- landing(X, W).
landing(floor, dry).
landing(puddle, wet).
landing(fixed(gem), dry) :- gain(gems, 1).

% a straight segment: on into any segment, out onto floor, a puddle or a
% gem, killed by spikes, a flame or a fire, else bounce
pp(S, entered, I, D) + pipe(Q) => pipe(S) + pp(Q, entered, I, D) @ R :- dir(D), straight(S), segment(Q), swap, pipe_beat(R).
pp(S, entered, I, D) + X => pipe(S) + C @ R :- dir(D), straight(S), out(runner(I), D, X, C), swap, pipe_beat(R).
pp(S, entered, _, D) + X => fixed(dead) + X @ R :- dir(D), straight(S), lethal(X), remove(source), pipe_beat(R).
pp(S, entered, I, D) + fixed(K) => pp(S, entered, I, B) + fixed(K) @ R :- dir(D), straight(S), rebounds(K), back(D, B), pipe_beat(R).
pp(S, entered, I, D) + X => pp(S, entered, I, B) + X @ R :- dir(D), straight(S), harmless(X), back(D, B), pipe_beat(R).
ph(S, entered, Z, O, D) + pipe(Q) => pipe(S) + ph(Q, entered, Z, O, D) @ R :- dir(D), straight(S), segment(Q), swap, pipe_beat(R).
ph(S, entered, Z, O, D) + X => pipe(S) + C @ R :- dir(D), straight(S), out(snake(Z, O), D, X, C), swap, pipe_beat(R).
ph(S, entered, _, _, D) + X => fixed(dead) + X @ R :- dir(D), straight(S), lethal(X), remove(source), pipe_beat(R).
ph(S, entered, Z, O, D) + fixed(K) => ph(S, entered, Z, O, B) + fixed(K) @ R :- dir(D), straight(S), rebounds(K), back(D, B), pipe_beat(R).
ph(S, entered, Z, O, D) + X => ph(S, entered, Z, O, B) + X @ R :- dir(D), straight(S), harmless(X), back(D, B), pipe_beat(R).
rebounds(K) :- solid(K).
rebounds(K) :- pushable(K).
rebounds(door(_)).

% a junction: left, then right, then ahead, then back; a turn enters only
% the straight segment aligned with it
pp(j, entered, I, D) + pipe(Q) => pipe(j) + pp(Q, entered, I, L) @ R :- dir(L), left(D, L), aligned(Q, L), swap, pipe_beat(R).
pp(j, entered, I, D) + X => pp(j, left_tried, I, D) + X @ R :- dir(L), left(D, L), closed(X, L), pipe_beat(R).
pp(j, left_tried, I, D) + pipe(Q) => pipe(j) + pp(Q, entered, I, Rt) @ R :- dir(Rt), right(D, Rt), aligned(Q, Rt), swap, pipe_beat(R).
pp(j, left_tried, I, D) + X => pp(j, both_tried, I, D) + X @ R :- dir(Rt), right(D, Rt), closed(X, Rt), pipe_beat(R).
pp(j, both_tried, I, D) + pipe(Q) => pipe(j) + pp(Q, entered, I, D) @ R :- dir(D), aligned(Q, D), swap, pipe_beat(R).
pp(j, both_tried, I, D) + X => pp(j, both_tried, I, B) + X @ R :- dir(D), closed(X, D), back(D, B), pipe_beat(R).
ph(j, entered, Z, O, D) + pipe(Q) => pipe(j) + ph(Q, entered, Z, O, L) @ R :- dir(L), left(D, L), aligned(Q, L), swap, pipe_beat(R).
ph(j, entered, Z, O, D) + X => ph(j, left_tried, Z, O, D) + X @ R :- dir(L), left(D, L), closed(X, L), pipe_beat(R).
ph(j, left_tried, Z, O, D) + pipe(Q) => pipe(j) + ph(Q, entered, Z, O, Rt) @ R :- dir(Rt), right(D, Rt), aligned(Q, Rt), swap, pipe_beat(R).
ph(j, left_tried, Z, O, D) + X => ph(j, both_tried, Z, O, D) + X @ R :- dir(Rt), right(D, Rt), closed(X, Rt), pipe_beat(R).
ph(j, both_tried, Z, O, D) + pipe(Q) => pipe(j) + ph(Q, entered, Z, O, D) @ R :- dir(D), aligned(Q, D), swap, pipe_beat(R).
ph(j, both_tried, Z, O, D) + X => ph(j, both_tried, Z, O, B) + X @ R :- dir(D), closed(X, D), back(D, B), pipe_beat(R).
% closed(X, D): a junction cannot leave toward D into X
closed(floor, _). closed(puddle, _). closed(fixed(_), _).
closed(pipe(Q), D) :- direction(D), segment(Q), \+ aligned(Q, D).
closed(imp(_, _), _). closed(m(_), _). closed(fly(_, _, _), _).
closed(me(_, _, _), _). closed(wait(_, _, _), _). closed(fumble(_, _, _), _). closed(pp(_, _, _, _), _).
closed(hd(_, _, _, _, _), _). closed(sn(_), _). closed(ph(_, _, _, _, _), _).

% --- flames ---------------------------------------------------------------------

% a flame walks on over floor, goes out in a puddle (soaking it up), kills a
% player it walks into, and turns left at anything else
m(D) + floor => floor + m(D) @ R :- dir(D), flame_beat(R).
m(D) + puddle => floor + floor @ R :- dir(D), flame_beat(R).
m(D) + X => m(D) + fixed(dead) @ R :- dir(D), prey(X), remove(target), flame_beat(R).
m(D) + X => m(L) + X @ R :- dir(D), blocks_flame(X), left(D, L), flame_beat(R).
prey(me(_, _, _)). prey(wait(_, _, _)). prey(fumble(_, _, _)). prey(hd(_, _, _, _, _)).
blocks_flame(fixed(_)). blocks_flame(pipe(_)). blocks_flame(imp(_, _)). blocks_flame(m(_)). blocks_flame(fly(_, _, _)). blocks_flame(pp(_, _, _, _)).
blocks_flame(sn(B)) :- fireproof(B). blocks_flame(ph(_, _, _, _, _)).
fireproof(body(_, _, _)). fireproof(burning(_)).

% --- the snake --------------------------------------------------------------------

% The head is hd(Gait, D, S, O, W): heading D, stored length S, the object
% O it carries (or none) and W, wet while it stands in a puddle. A moving
% head steps forward every beat; a side arrow turns it and steps it that
% way, as in snake.pl. Each step leaves a body cell pointing at the cell it
% moved into, wet if the head was. While S > 0 the step pays a unit out:
% the body cell is fed, which the tail digests by skipping a beat, so the
% snake grows by one.

% enter(X, O, O2, W2): a head holding O steps into X and holds O2, wet or
% dry: floor, a puddle, a gem (scored), an object (picked up by an empty
% head) or a door (opened by its key, used up)
enter(floor, O, O, dry).
enter(puddle, O, O, wet).
enter(fixed(gem), O, O, dry) :- gain(gems, 1).
enter(fixed(obj(P)), none, P, dry) :- object(P).
enter(fixed(door(C)), key(C), none, dry).

% payout(S, S2, Meal, Q): a step pays out one unit of the stored length S,
% leaving S2, with chance Q; in the doubling range S halves with chance 2/S
% a unit, so the units paid out average S
payout(0, 0, plain, 1).
payout(S, S1, fed, 1) :- linear_top(L), between(1, L, S), S1 is S - 1.
payout(S, H, fed, Q) :- doubled(S), H is S // 2, Q is 2 / S.
payout(S, S, fed, Q) :- doubled(S), Q is 1 - 2 / S.

% the rates: ahead/3 steps forward, held back while a side arrow is held;
% steer/3 follows an arrow
side(H, D) :- is_next_dir(H, D).
side(H, D) :- is_next_dir(D, H).
ahead(H, Q, R) :- snake_beat(B), is_next_dir(H, A), is_next_dir(C, H),
    key_dir(KA, A), key(KA, GA), key_dir(KC, C), key(KC, GC), BQ is B * Q, R = BQ * (1 - GA) * (1 - GC).
steer(D, Q, R) :- snake_beat(B), key_dir(K, D), key(K, G), BQ is B * Q, R = BQ * G.

hd(moving, H, S, O, W) + X => sn(body(H, W, M)) + hd(moving, H, S2, O2, W2) @ R :-
    dir(H), enter(X, O, O2, W2), payout(S, S2, M, Q), swap, ahead(H, Q, R).
hd(moving, H, S, O, W) + X => sn(body(D, W, M)) + hd(moving, D, S2, O2, W2) @ R :-
    dir(D), side(H, D), enter(X, O, O2, W2), payout(S, S2, M, Q), swap, steer(D, Q, R).
% its own body, another snake, spikes, a flame or a fire kill it
hd(moving, H, _, _, _) + X => fixed(dead) + X @ R :- dir(H), kills_snake(X), remove(source), ahead(H, 1, R).
hd(moving, H, _, _, _) + X => fixed(dead) + X @ R :- dir(D), side(H, D), kills_snake(X), remove(source), steer(D, 1, R).
kills_snake(sn(_)). kills_snake(hd(_, _, _, _, _)).
kills_snake(fixed(spikes)). kills_snake(fixed(fire(_))). kills_snake(m(_)).

% Anything else ahead stalls it: the head is bunched and cannot move until
% the tail has contracted into it. The tail keeps contracting a cell a
% beat, and the head counts the beats into S: one a beat up to 2^N, then
% doubling at 1/(S - 1) of the beat rate (S beats on average, the clock's
% delay included), up to 2^(N+K).
hd(moving, H, S, O, W) + X => hd(bunched, H, S, O, W) + X @ R :- dir(H), stalls(X, O), ahead(H, 1, R).
hd(bunched, H, S, O, W) + X => hd(bunched, H, S1, O, W) + X @ R :- dir(H), linear_top(L), S < L, S1 is S + 1, snake_beat(R).
hd(bunched, H, S, O, W) + X => hd(bunched, H, S2, O, W) + X @ R :- dir(H), doubled(S2), S is S2 // 2, snake_pace(P), R is P / (S - 1).
% stalls(X, O): what stops a head holding O
stalls(fixed(K), _) :- snake_wall(K).
stalls(fixed(obj(P)), O) :- object(P), object(O).
stalls(fixed(door(C)), O) :- slot(O), O \== key(C).
stalls(pipe(_), _). stalls(imp(_, _), _). stalls(fly(_, _, _), _).
stalls(me(_, _, _), _). stalls(wait(_, _, _), _). stalls(fumble(_, _, _), _). stalls(pp(_, _, _, _), _).
stalls(ph(_, _, _, _, _), _).
snake_wall(K) :- solid(K), K \= obj(_).
snake_wall(K) :- pushable(K).

% The tail contracts into the body cell it points to, taking its pointer and
% its wetness, and a meal to digest if the cell was fed; a tail with a meal
% stays a beat instead. It contracts into a bunched head, which is then a
% lone head, and into a skull. A tail whose head has gone just goes.
sn(tail(D, 0, _)) + sn(body(E, W, M)) => floor + sn(tail(E, N, W)) @ R :- dir(D), meals(M, N), snake_beat(R).
sn(tail(D, 1, W)) + X => sn(tail(D, 0, W)) + X @ R :- dir(D), snake_beat(R).
sn(tail(D, 0, _)) + hd(bunched, E, S, O, W) => floor + hd(lone, E, S, O, W) @ R :- dir(D), snake_beat(R).
sn(tail(D, 0, _)) + X => floor + X @ R :- dir(D), headless(X), snake_beat(R).
meals(plain, 0).
meals(fed, 1).
headless(fixed(dead)). headless(floor). headless(puddle).

% A lone head is a snake of one cell. It steps the way of any arrow (into
% a pipe too, see below); when
% it holds a stored length, the cell it leaves becomes the tail and it is a
% moving head that pays the rest out. Blocked, it turns to face the way.
% It throws its object with t and uses it with u, as the runner does.
hd(lone, _, S, O, W) + X => C + Y @ R :- dir(D), enter(X, O, O2, W2), lone_step(S, D, W, O2, W2, C, Y, Q), swap, steer(D, Q, R).
lone_step(0, D, _, O, W, floor, hd(lone, D, 0, O, W), 1).
lone_step(S, D, W, O, W2, sn(tail(D, 0, W)), hd(moving, D, S2, O, W2), Q) :- S > 0, payout(S, S2, _, Q).
hd(lone, _, _, _, _) + X => fixed(dead) + X @ R :- dir(D), kills_snake(X), remove(source), steer(D, 1, R).
hd(lone, F, S, O, W) + X => hd(lone, D, S, O, W) + X @ R :- dir(D), F \== D, stalls(X, O), \+ way_in(X, D), steer(D, 1, R).
% only a lone head enters a pipe, along a straight segment's axis or into a
% junction from any side, and rides it as one cell (see "pipes")
hd(lone, _, S, O, _) + pipe(Q) => floor + ph(Q, entered, S, O, D) @ R :- dir(D), enters(Q, D), swap, steer(D, 1, R).
way_in(pipe(Q), D) :- enters(Q, D).
hd(lone, F, S, O, W) + floor => hd(lone, F, S, none, W) + fly(O, F, N) @ R :- dir(F), object(O), throw_range(N), pressed(throw, R).
hd(lone, F, S, O, W) + X => hd(lone, F, S, L, W) + Y @ R :- dir(F), works(O, F, X, Y, L), odds(O, Q), pressed(use, Q, R).
hd(lone, F, S, O, W) + X => hd(lone, F, S, none, W) + X @ R :- dir(F), acts_on(O, X), failed(O, none), odds(O, Q), Q1 is 1 - Q, pressed(use, Q1, R).
hd(lone, F, S, O, W) + X => hd(fumbled, F, S, O, W) + X @ R :- dir(F), acts_on(O, X), failed(O, O), odds(O, Q), Q1 is 1 - Q, pressed(use, Q1, R).
hd(fumbled, F, S, O, W) + X => hd(lone, F, S, O, W) + X @ R :- dir(F), fast(R).

% --- burning snakes ---------------------------------------------------------------

% A snake burns like a slow fuse. A flame that walks into a dry tail sets it
% burning; a wet tail it dries, and turns away. A burning segment burns out
% after a beat (its clock), to ash and then floor, and sets the segment it
% points to burning, so the fire runs along the body toward the head, a
% segment a beat. A wet segment stops it: the fire goes out there, and the
% segment, dry now, is the tail of what is left. Reaching the head, the fire
% kills it, unless the head is wet, when it goes out and leaves a lone
% head. A burning segment also lights the flammable fixtures beside it.
m(D) + sn(tail(E, _, dry)) => m(D) + sn(burning(E)) @ R :- dir(D), flame_beat(R).
m(D) + sn(tail(E, N, wet)) => m(L) + sn(tail(E, N, dry)) @ R :- dir(D), left(D, L), flame_beat(R).
sn(burning(D)) + sn(body(E, dry, _)) => fixed(ash) + sn(burning(E)) @ R :- dir(D), snake_beat(R).
sn(burning(D)) + sn(body(E, wet, M)) => fixed(ash) + sn(tail(E, N, dry)) @ R :- dir(D), meals(M, N), snake_beat(R).
sn(burning(D)) + hd(_, _, _, _, dry) => fixed(ash) + fixed(dead) @ R :- dir(D), remove(target), snake_beat(R).
sn(burning(D)) + hd(_, E, S, O, wet) => fixed(ash) + hd(lone, E, S, O, dry) @ R :- dir(D), snake_beat(R).
sn(burning(D)) + X => fixed(ash) + X @ R :- dir(D), unburnt(X), snake_beat(R).
fixed(ash) + X => floor + X @ R :- dir(0), snake_beat(R).
fixed(K) + sn(burning(D)) => fixed(fire(K)) + sn(burning(D)) @ R :- flammable(K), direction(D), ignite_rate(R).
% unburnt(X): what a burning segment can point at that does not catch
unburnt(floor). unburnt(puddle). unburnt(fixed(_)). unburnt(pipe(_)).
unburnt(imp(_, _)). unburnt(m(_)). unburnt(fly(_, _, _)). unburnt(me(_, _, _)).
unburnt(wait(_, _, _)). unburnt(fumble(_, _, _)). unburnt(pp(_, _, _, _)). unburnt(ph(_, _, _, _, _)).
unburnt(sn(tail(_, _, _))). unburnt(sn(burning(_))).

% --- fire -------------------------------------------------------------------------

% a flame or a burning fixture next to a flammable one sets it alight; a
% burning fixture burns out to floor once its clock (burn_time/1) is up
fixed(K) + m(D) => fixed(fire(K)) + m(D) @ R :- flammable(K), direction(D), ignite_rate(R).
fixed(K) + fixed(fire(J)) => fixed(fire(K)) + fixed(fire(J)) @ R :- flammable(K), flammable(J), ignite_rate(R).
fixed(fire(K)) + X => floor + X @ R :- dir(0), flammable(K), beat(R).

% --- water --------------------------------------------------------------------------

% a drain puts puddles down on the floor next to it and soaks them up again
fixed(drain) + floor => fixed(drain) + puddle @ R :- drain_fill(R).
fixed(drain) + puddle => fixed(drain) + floor @ R :- drain_soak(R).

% --- eyes and wires -------------------------------------------------------------

fixed(eye(D, N, armed)) + me(I, P, F) => fixed(eye(D, N, seen)) + me(I, P, F) @ R :- N > 0, fast(R).
fixed(eye(D, N, armed)) + wait(I, P, E) => fixed(eye(D, N, seen)) + wait(I, P, E) @ R :- N > 0, fast(R).
fixed(eye(D, N, seen)) + fixed(wire(E, off)) => fixed(eye(D, N1, spent)) + fixed(wire(E, on)) @ R :-
    dir(D), direction(E), N > 0, N1 is N - 1, fast(R).
fixed(eye(D, N, spent)) + floor => fixed(eye(D, N, armed)) + floor @ R :- direction(D), N > 0, fast(R).
fixed(wire(D, on)) + fixed(wire(E, off)) => fixed(wire(D, off)) + fixed(wire(E, on)) @ R :- dir(D), direction(E), fast(R).
fixed(wire(D, on)) + floor => fixed(wire(D, off)) + fixed(bars) @ R :- dir(D), fast(R).
fixed(wire(D, on)) + fixed(bars) => fixed(wire(D, off)) + floor @ R :- dir(D), fast(R).

% --- clocks ---------------------------------------------------------------------

clock(me(_, _, _), 1000, M) :- pace(P), M is 1 / P.
clock(pp(_, _, _, _), 1000, M) :- pipe_pace(P), M is 1 / P.
clock(m(_), 1000, M) :- flame_pace(P), M is 1 / P.
clock(fixed(fire(_)), 10, M) :- burn_time(M).
clock(hd(M, _, _, _, _), 1000, T) :- beating(M), snake_pace(P), T is 1 / P.
clock(sn(tail(_, _, _)), 1000, T) :- snake_pace(P), T is 1 / P.
clock(sn(burning(_)), 1000, T) :- snake_pace(P), T is 1 / P.
clock(fixed(ash), 1000, T) :- snake_pace(P), T is 1 / P.
clock(ph(_, _, _, _, _), 1000, M) :- pipe_pace(P), M is 1 / P.
beating(moving). beating(bunched). beating(lone).

% --- drawing --------------------------------------------------------------------

hue(red, '#e5534b').
item_icon(key(C), 'lorc/key', H) :- hue(C, H).
item_icon(potion, 'lorc/potion-ball', '#b77be0').
item_icon(wrench, 'sbed/wrench', '#c9ccd1').
item_icon(pickaxe, 'lorc/mining', '#d9a066').
item_icon(water, 'delapouite/full-wood-bucket', '#5fb4f0').
item_icon(bucket, 'delapouite/empty-wood-bucket', '#b08a5a').
item_icon(match, 'lorc/match-tip', '#f2a65a').
heavy_icon(barrel, 'delapouite/barrel', '#b0773f').
heavy_icon(crate, 'delapouite/wooden-crate', '#a0703a').
heavy_icon(block, 'lorc/stone-block', '#a8a39a').
fixture_icon(K, Ic, H) :- heavy_icon(K, Ic, H).
fixture_icon(wood, 'delapouite/packed-planks', '#b0773f').

color(fixed(wall), '#4a4440'). color(fixed(rock), '#2e2a26').
color(fixed(wire(_, off)), '#4a4440'). color(fixed(wire(_, on)), '#8a6d2a').
color(fixed(eye(_, _, _)), '#4a4440'). color(fixed(bars), '#3a3530').
color(fixed(door(C)), H) :- hue(C, H).
color(fixed(wood), '#4d3420'). color(fixed(fire(_)), '#5a2a10').
color(fixed(drain), '#4a4440'). color(puddle, '#1d3448').
color(pipe(_), '#1d2a33'). color(pp(_, _, _, _), '#1d2a33'). color(ph(_, _, _, _, _), '#1d2a33').
color(fixed(dead), '#4a1010').
color(sn(_), '#24502a'). color(hd(_, _, _, _, _), '#24502a').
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
edge(0, 0.4, 0). edge(1, 0, 0.4). edge(2, -0.4, 0). edge(3, 0, -0.4).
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
icon(puddle, 'lorc/droplet-splash', [color('#5fb4f0'), scale(0.7)]).
icon(imp(K, _), Ic, [color(H)]) :- heavy_icon(K, Ic, H).
icon(fixed(door(_)), 'delapouite/locked-door', [color('#1a1714')]).
icon(fixed(obj(O)), Ic, [color(H)]) :- item_icon(O, Ic, H).
icon(fly(O, _, _), Ic, [color(H), scale(0.6)]) :- item_icon(O, Ic, H).
icon(pipe(S), 'delapouite/plain-square', Opts) :- pipe_icon(S, Opts).
icon(pp(S, _, _, _), 'delapouite/plain-square', Opts) :- pipe_icon(S, Opts).
icon(pp(_, _, _, _), 'delapouite/person', [color('#7fe0ff'), scale(0.7)]).
icon(pp(_, _, _, D), Ic, Opts) :- pointer(D, '#7fe0ff', Ic, Opts).
icon(m(_), 'lorc/fire-bowl', [color('#ff8a3d')]).
icon(m(D), Ic, Opts) :- pointer(D, '#ffd27f', Ic, Opts).
icon(me(_, _, _), 'delapouite/person', [color('#7fe0ff')]).
icon(me(_, _, F), Ic, Opts) :- pointer(F, '#7fe0ff', Ic, Opts).
icon(wait(_, _, _), 'delapouite/person', [color('#7fe0ff')]).
icon(fumble(_, _, _), 'delapouite/person', [color('#c0a0ff')]).
icon(me(I, _, _), Ic, [color(H), scale(0.35), at(X, Y)]) :- nth1(K, I, O), item_icon(O, Ic, H), slot_at(K, X, Y).
icon(fixed(dead), 'lorc/dread-skull', [color('#ff8080')]).
% the snake's head points down in its art: turn/1 turns it to face up
snake_hue(moving, '#b8f07a'). snake_hue(bunched, '#e0d070'). snake_hue(lone, '#8ff0c0'). snake_hue(fumbled, '#c0a0ff').
icon(hd(M, D, _, _, _), 'delapouite/snake-tongue', [color(H), face(D), turn(180)]) :- snake_hue(M, H).
icon(hd(_, _, _, O, _), Ic, [color(H), scale(0.35), at(0.3, 0.3)]) :- item_icon(O, Ic, H).
icon(sn(body(_, _, plain)), 'delapouite/plain-circle', [color('#8fd16a'), scale(0.6)]).
icon(sn(body(_, _, fed)), 'delapouite/plain-circle', [color('#c8f08a'), scale(0.75)]).
icon(sn(tail(_, _, _)), 'delapouite/plain-circle', [color('#8fd16a'), scale(0.35)]).
icon(sn(B), 'lorc/drop', [color('#5fb4f0'), scale(0.3)]) :- wet_segment(B).
icon(ph(S, _, _, _, _), 'delapouite/plain-square', Opts) :- pipe_icon(S, Opts).
icon(ph(_, _, _, _, D), 'delapouite/snake-tongue', [color('#8ff0c0'), scale(0.7), face(D), turn(180)]).
icon(hd(_, _, _, _, wet), 'lorc/drop', [color('#5fb4f0'), scale(0.3), at(-0.3, 0.3)]).
wet_segment(body(_, wet, _)). wet_segment(tail(_, _, wet)).
icon(sn(burning(_)), 'lorc/small-fire', [color('#ff8a3d'), scale(0.8)]).
icon(fixed(ash), 'lorc/burning-embers', [color('#8a7f74'), scale(0.7)]).

% --- game layer -----------------------------------------------------------------

character(runner, me(I, 0, 3)) :- empty_inventory(I).
character(snake, hd(lone, 0, S, none, dry)) :- start_length(S).
spawn(runner, X, Y) :- rows(Rows), find_in_rows(Rows, '@', X, Y).
spawn(snake, X, Y) :- rows(Rows), find_in_rows(Rows, '&', X, Y).
view(me(_, _, _), 9). view(pp(_, _, _, _), 9). view(wait(_, _, _), 9). view(fumble(_, _, _), 9).
view(hd(_, _, _, _, _), 9). view(ph(_, _, _, _, _), 9).

meter(gems, stock(0, 0, 999)).
meter(left, count(fixed(gem))).
meter(strength, stock(0, 0, 9)).
show(gems, number(2), 'GEMS', top_left).
show(left, number(2), 'LEFT', top_right).
show(strength, pips(2, '#b77be0'), 'STRENGTH', bottom_left).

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
% leaves that gem out of reach. The pipe below the start room is laid the
% wrong way at its top, so walking down into it needs the wrench first.
% tests/test_pipeline.mjs plays this route through to the last gem.

include('../lib/rows.pl').   % draw_rows/1, find_in_rows/4
world_size(24, 19).
begin :- rows(Rows), draw_rows(Rows).

rows(['RRRRRRRRRRRRRRRRRRRRRRRR',
      'R@     ##       ##v<<<ER',
      'R p   #*#   x    D    *R',
      'R   x  ##  *    ##     R',
      'R w     B   k   ##     R',
      'R       #       ## *   R',
      'R  b xp # x  *  ##     R',
      'R a     #   M   ####|##R',
      'R &     #       ####|##R',
      'R###=###########RRRR|##R',
      'Rxxx|xxxRRRRRRRRRRRR|RRR',
      'Rxxx|xxxRRRRRRRRRRRR|RRR',
      'Rxxx|xxxRRRRRRRRRRRR|RRR',
      'RRRR+=======+=======+RRR',
      'RRRRRRRRRRRR|RRRRRRRRRRR',
      'RRRRRRRRRRRR|RRRRRRRRRRR',
      'RRRRRRRRRR   * RRRRRRRRR',
      'RRRRRRRRRR *   RRRRRRRRR',
      'RRRRRRRRRRRRRRRRRRRRRRRR']).
legend('R', fixed(rock)).
legend('#', fixed(wall)).
legend(' ', floor).
legend('@', floor).                     % where the runner starts
legend('&', floor).                     % where the snake starts
legend('*', fixed(gem)).
legend(x, fixed(spikes)).
legend('B', fixed(crate)).
legend(p, fixed(obj(potion))).
legend(k, fixed(obj(key(red)))).
legend(w, fixed(obj(wrench))).
legend(a, fixed(obj(pickaxe))).
legend(b, fixed(obj(water))).
legend('D', fixed(door(red))).
legend('M', m(0)).
legend('=', pipe(h)).
legend('|', pipe(v)).
legend('+', pipe(j)).
legend('<', fixed(wire(2, off))).
legend(v, fixed(wire(1, off))).
legend('E', fixed(eye(2, 1, armed))).
