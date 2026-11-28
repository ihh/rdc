% Gems: collect every gem in a generated cave while hunters roam it (or
% play a hunter). You see
% only the cells around you (view/2), drawn as icons. Hunters crawl along
% their heading and turn at random; one that faces you knocks you down for a
% couple of seconds, and the third time it catches you. WASD drops a stone
% that blocks them, from the three you carry (a new one every sixteen
% seconds); stones crumble after ten seconds or so.

cell(rock). cell(floor). cell(gem). cell(stone). cell(remains).
cell(player(S, L)) :- between(0, 3, S), between(1, 3, L).    % stones in hand, lives
cell(stunned(S, L)) :- between(0, 3, S), between(1, 2, L).
cell(h(D)) :- direction(D).                                   % a hunter heading D

% hunters crawl ahead, turn, and catch the player they face (rates on the
% bond toward the heading). A hunter is a character too: under a cursor, an
% arrow toward its heading crawls and one elsewhere turns that way, at 8 a
% second; with no one playing it crawls at 2 and turns at 1.2. A catch
% scores for the hunter's terminal.
h(D) + floor => floor + h(D) @ R :- dir(D), key_dir(K, D), swap, ( idle(G), R = 2.0 * G ; key(K, G), R = 8 * G ).
h(D) + X => h(E) + X @ R :- dir(D), cell(X), direction(E), E \== D, key_dir(K, E),
    ( idle(G), R = 1.2 * G ; key(K, G), R = 8 * G ).
h(D) + player(S, L) => h(D) + stunned(S, L1) @ 16.0 :- dir(D), L > 1, L1 is L - 1, gain(catches, 1).
h(D) + player(_, 1) => h(D) + remains @ 16.0 :- dir(D), remove(target), gain(catches, 1).
% a stunned player is back up in two seconds or so (0.125 on each of four bonds)
stunned(S, L) + X => player(S, L) + X @ 0.125 :- cell(X).
% stones crumble: 0.025 on each of a stone's four bonds, so 0.1 in all, and
% a stone lasts ten seconds on average (a wall, not a cage)
stone + X => floor + X @ 0.025 :- cell(X).

% the player steps toward a held (or tapped) arrow and drops a stone toward
% a WASD key, at 10 a second; with no one playing it wanders, and now and
% then drops a stone; it picks up a stone every sixteen seconds
key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
drop_key(d, 0). drop_key(s, 1). drop_key(a, 2). drop_key(w, 3).
step(player(S, L), floor, floor, player(S, L)) :- swap.
step(player(S, L), gem, floor, player(S, L)) :- swap, gain(gems, 1).
drop(player(S, L), floor, player(S1, L), stone) :- S > 0, S1 is S - 1.
A + B => C + D @ R :- dir(Dir), step(A, B, C, D), direction(Dir),
    ( key_dir(K, Dir), key(K, G), R = 10 * G ; idle(G), R = 0.5 * G ).
A + B => C + D @ R :- dir(Dir), drop(A, B, C, D), direction(Dir),
    ( drop_key(K, Dir), key(K, G), R = 10 * G ; idle(G), R = 0.01 * G ).
player(S, L) + X => player(S1, L) + X @ 0.015625 :- cell(X), S < 3, S1 is S + 1.

color(rock, '#3a3f47'). color(floor, '#12161d'). color(gem, '#12161d').
color(stone, '#5b5348'). color(player(_, _), '#12161d'). color(stunned(_, _), '#3a1a1a').
color(remains, '#5a1a1a'). color(h(_), '#12161d').

icon(player(_, _), 'delapouite/person', [color('#5fd3e8')]).
icon(player(S, _), 'lorc/stone-block', [color('#c9b99a'), scale(0.35), at(0.3, 0.3)]) :- S > 0.
icon(stunned(_, _), 'delapouite/person', [color('#5f8a98'), turn(90)]).
icon(remains, 'lorc/dread-skull', [color('#ff8080')]).
icon(gem, 'lorc/cut-diamond', [color('#7fd4ff')]).
icon(stone, 'lorc/stone-block', [color('#c9b99a')]).
icon(h(D), 'lorc/ghost', [color('#e07ae6'), face(D)]).

% --- game layer ---------------------------------------------------------

character(explorer, player(3, 3)).
spawn(explorer, X, Y) :- member(X-Y, [2-2, 3-2, 2-3, 3-3]).
agents(explorer, 3).
character(hunter, h(2)).
spawn(hunter, X, Y) :- member(X-Y, [36-36, 35-36, 36-35, 35-35]).
agents(hunter, 2).
view(h(_), 7).
view(player(_, _), 7). view(stunned(_, _), 7).
remove_cursor_if_unresponsive.
may_be_unresponsive(stunned(_, _)).

meter(gems, stock(0, 0, 999)).                                % a score
meter(left, count(gem)).
meter(catches, stock(0, 0, 999)).
show(gems, number(3), 'GEMS', top_left).
show(left, number(3), 'LEFT', top_right).
show(catches, number(2), 'CATCHES', bottom_left).

happen(inf, world(won), 20) :- count_type(gem, 0), finish('Every gem collected').
% the hunters win when no explorer is left (once there has been one)
happen(inf, world(lost), 20) :-
    count_type(player(_, _), N1), count_type(stunned(_, _), N2),
    (   N1 + N2 > 0 -> store(explorers, yes)
    ;   recall(explorers, yes), finish('The hunters caught everyone') ).
happen(inf, terminal(caught), 20) :- self(T), removed(T), finish('The hunters caught you').

% the hunter's curriculum: a hunter whose terminal has gone fifteen seconds
% without a catch is moved near the explorer (its old cell cleared), on
% floor three cells away, facing them
happen(inf, terminal(nearer), 1) :-
    self(T), locate(T, HX, HY), read(HX, HY, h(_)), measure(T, catches, C),
    ( recall(seen, C), recall(waited, W0) -> W is W0 + 1 ; W = 0 ),
    store(seen, C),
    (   W >= 15, near_explorer(X, Y, D)
    ->  write(HX, HY, floor), respawn(T, X, Y, h(D)), store(waited, 0)
    ;   store(waited, W) ).
near_explorer(X, Y, D) :-
    read(PX, PY, player(_, _)), approach(DX, DY), X is PX + DX, Y is PY + DY,
    read(X, Y, floor), \+ occupied(X, Y), facing(DX, DY, D).
occupied(X, Y) :- cursor_at(X, Y, _).
approach(DX, DY) :- member(DX-DY, [3-0, -3-0, 0-3, 0-(-3), 2-2, -2-2, 2-(-2), -2-(-2)]).
facing(DX, DY, D) :- ( abs(DX) >= abs(DY) -> ( DX > 0 -> D = 2 ; D = 0 ) ; ( DY > 0 -> D = 3 ; D = 1 ) ).

% the cave: a border of rock, a clear corner to start in, and a scatter of
% rock, gems and hunters from a fixed hash of the coordinates
world_size(40, 40).
begin :- forall(( between(0, 39, X), between(0, 39, Y) ), ( cave(X, Y, S), write(X, Y, S) )).
cave(X, Y, S) :-
    (   ( X =:= 0 ; Y =:= 0 ; X =:= 39 ; Y =:= 39 ) -> S = rock
    ;   X =< 5, Y =< 5 -> S = floor
    ;   X >= 33, Y >= 33 -> S = floor                  % the hunters' corner
    ;   hash(X, Y, H), scatter(H, X, Y, S) ).
hash(X, Y, H) :- H is ((X * 7919 + Y * 104729 + X * Y * 31) xor (X * Y * Y)) mod 100.
scatter(H, _, _, rock) :- H < 22.
scatter(H, _, _, gem) :- H >= 22, H < 24.
scatter(H, X, Y, h(D)) :- H =:= 24, D is (X + Y) mod 4.
scatter(H, _, _, floor) :- H > 24.

% --- learned agents (agent_training_plan.md) ----------------------------
drive(gem_seeker, player(_, _), []).    % gem_seeker plays the player, told nothing more
reward(gem_seeker, gems).               % and is rewarded for each gem collected
drive(hunt, h(_), []).                  % hunt plays a hunter
reward(hunt, catches).                  % and is rewarded for each catch
