% Pipeline: a port of the BBC Micro game to local reactions. Collect every
% gem in a maze of rooms and pipes. Walking into spikes, a flame or a fire
% kills you. Flames wander the halls; a flame that walks into you kills you
% too.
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
% --- fixtures, and the size of the tables ------------------------------------
%
% Everything that stays where it is until something acts on it (walls,
% gems, spikes, crates, doors, objects lying on the floor, eyes, wires,
% drains and burning fixtures) is a fixture, fixed(K). The grouping is for
% the compiler. A rule that looks at whatever is next to it would otherwise
% be tabulated over every neighbor state, and the player's states run into
% the thousands. Such rules call helpers like kind/1 below instead, which
% list the kinds of state by pattern, one clause each; the compiler unfolds
% the call into one case per kind, keyed on the few fields that case reads
% (it unfolds at most 16 clauses at a time). With the fixtures as one kind,
% a rule that treats them alike takes one case where it would take twenty.
%
% --- what is left out --------------------------------------------------------
%
% Gems are collected by walking into them, as in gems.pl, not carried. A
% junction never lets the player out onto floor. There is one hand-made
% level and no lives.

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

fixture(wall). fixture(rock). fixture(gem). fixture(spikes).
fixture(dead). fixture(bars). fixture(wood). fixture(drain).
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
kind(floor). kind(puddle). kind(fixed(_)). kind(pipe(_)).   % any cell at all
kind(imp(_, _)). kind(m(_)). kind(fly(_, _, _)).
kind(me(_, _, _)). kind(wait(_, _, _)). kind(fumble(_, _, _)). kind(pp(_, _, _, _)).
harmless(imp(_, _)). harmless(fly(_, _, _)).           % moving, but not a flame
harmless(me(_, _, _)). harmless(wait(_, _, _)). harmless(fumble(_, _, _)). harmless(pp(_, _, _, _)).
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
solid(wood). solid(drain).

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
fumble(I, P, F) + X => me(I, P, F) + X @ R :- dir(F), kind(X), fast(R).
% what is left in the first slot after a use: the object it became, or the
% next object moved up when it was used up
in_hand(none, T, I) :- snoc(T, none, I).
in_hand(L, T, [L|T]) :- object(L).

% works(O, F, X, Y, L): O used facing F turns X into Y and becomes L (none:
% used up). A wrench turns a straight pipe, a pick-axe breaks a wall, a full
% bucket puts out a flame or a fire and is then empty, an empty bucket fills
% from a puddle or a drain, and a match lights a flammable fixture, or a
% flame heading F on bare floor.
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
immovable(bars). immovable(wood). immovable(drain). immovable(fire(_)). immovable(obj(_)).
immovable(door(_)). immovable(wire(_, _)). immovable(eye(_, _, _)).
halts(pipe(_)). halts(imp(_, _)). halts(m(_)). halts(fly(_, _, _)).
halts(me(_, _, _)). halts(wait(_, _, _)). halts(fumble(_, _, _)). halts(pp(_, _, _, _)).
wait(I, P, D) + floor => floor + me(I, P1, D) @ R :- dir(D), P1 is P - 1, swap, gain(strength, -1), fast(R).
wait(I, P, D) + X => me(I, P, D) + X @ R :- dir(D), stays(X), fast(R).
stays(fixed(_)). stays(pipe(_)). stays(m(_)). stays(fly(_, _, _)). stays(puddle).   % occupied, but no impulse
stays(me(_, _, _)). stays(wait(_, _, _)). stays(fumble(_, _, _)). stays(pp(_, _, _, _)).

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

% a straight segment: on into any segment, out onto floor, a puddle or a
% gem, killed by spikes, a flame or a fire, else bounce
pp(S, entered, I, D) + pipe(Q) => pipe(S) + pp(Q, entered, I, D) @ R :- dir(D), straight(S), segment(Q), swap, pipe_beat(R).
pp(S, entered, I, D) + floor => pipe(S) + me(I, 0, D) @ R :- dir(D), straight(S), swap, pipe_beat(R).
pp(S, entered, I, D) + puddle => pipe(S) + me(I, 0, D) @ R :- dir(D), straight(S), swap, pipe_beat(R).
pp(S, entered, I, D) + fixed(gem) => pipe(S) + me(I, 0, D) @ R :- dir(D), straight(S), swap, gain(gems, 1), pipe_beat(R).
pp(S, entered, _, D) + X => fixed(dead) + X @ R :- dir(D), straight(S), lethal(X), remove(source), pipe_beat(R).
pp(S, entered, I, D) + fixed(K) => pp(S, entered, I, B) + fixed(K) @ R :- dir(D), straight(S), rebounds(K), back(D, B), pipe_beat(R).
pp(S, entered, I, D) + X => pp(S, entered, I, B) + X @ R :- dir(D), straight(S), harmless(X), back(D, B), pipe_beat(R).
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
% closed(X, D): a junction cannot leave toward D into X
closed(floor, _). closed(puddle, _). closed(fixed(_), _).
closed(pipe(Q), D) :- direction(D), segment(Q), \+ aligned(Q, D).
closed(imp(_, _), _). closed(m(_), _). closed(fly(_, _, _), _).
closed(me(_, _, _), _). closed(wait(_, _, _), _). closed(fumble(_, _, _), _). closed(pp(_, _, _, _), _).

% --- flames ---------------------------------------------------------------------

% a flame walks on over floor, goes out in a puddle (soaking it up), kills a
% player it walks into, and turns left at anything else
m(D) + floor => floor + m(D) @ R :- dir(D), flame_beat(R).
m(D) + puddle => floor + floor @ R :- dir(D), flame_beat(R).
m(D) + X => m(D) + fixed(dead) @ R :- dir(D), prey(X), remove(target), flame_beat(R).
m(D) + X => m(L) + X @ R :- dir(D), blocks_flame(X), left(D, L), flame_beat(R).
prey(me(_, _, _)). prey(wait(_, _, _)). prey(fumble(_, _, _)).
blocks_flame(fixed(_)). blocks_flame(pipe(_)). blocks_flame(imp(_, _)). blocks_flame(m(_)). blocks_flame(fly(_, _, _)). blocks_flame(pp(_, _, _, _)).

% --- fire -------------------------------------------------------------------------

% a flame or a burning fixture next to a flammable one sets it alight; a
% burning fixture burns out to floor once its clock (burn_time/1) is up
fixed(K) + m(D) => fixed(fire(K)) + m(D) @ R :- flammable(K), direction(D), ignite_rate(R).
fixed(K) + fixed(fire(J)) => fixed(fire(K)) + fixed(fire(J)) @ R :- flammable(K), flammable(J), ignite_rate(R).
fixed(fire(K)) + X => floor + X @ R :- dir(0), flammable(K), kind(X), beat(R).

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
color(pipe(_), '#1d2a33'). color(pp(_, _, _, _), '#1d2a33').
color(fixed(dead), '#4a1010').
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

% --- game layer -----------------------------------------------------------------

character(runner, me(I, 0, 3)) :- empty_inventory(I).
spawn(runner, X, Y) :- rows(Rows), find_in_rows(Rows, '@', X, Y).
view(me(_, _, _), 9). view(pp(_, _, _, _), 9). view(wait(_, _, _), 9). view(fumble(_, _, _), 9).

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
      'R       #       ####|##R',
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
