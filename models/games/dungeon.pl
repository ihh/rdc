% Dungeon: a crawl. Every rate is slowed fivefold by slow/2 (ordinary
% Prolog), so you can watch bolts fly. You see what is in your line of sight
% (sight/2, transparent/1) and remember what you have seen. Arrow keys move
% you, or turn you to face a wall; space fires a bolt the way you face, from
% the five you carry (one more every hundred seconds). Wolves prowl along
% their heading and bite what they face: three bites and you are dead.
% Collect the coins. Icons turn with their heading (icon/3, face/1).

cell(wall). cell(floor). cell(coin). cell(dead).
cell(me(D, B, L)) :- direction(D), between(0, 5, B), between(1, 3, L).   % you: facing D, bolts, lives
cell(wolf(D)) :- direction(D).
cell(bolt(D)) :- direction(D).

slow(R0, R) :- R is R0 / 5.             % the world at a fifth of its natural speed

% bolts fly straight, kill the first wolf, and stop at anything else (each
% on the bond toward its heading); a kill scores 10 for everyone
bolt(D) + floor => floor + bolt(D) @ R :- dir(D), slow(120, R).
bolt(D) + wolf(_) => floor + floor @ R :- dir(D), slow(120, R), all_gain(score, 10).
bolt(D) + X => floor + X @ R :- dir(D), cell(X), X \= floor, X \= wolf(_), slow(120, R).

% wolves prowl ahead, turn now and then, and bite the player they face; a
% wolf that bites turns back, and the third bite kills
wolf(D) + floor => floor + wolf(D) @ R :- dir(D), slow(1.5, R).
wolf(D) + X => wolf(E) + X @ R :- dir(D), cell(X), direction(E), E \== D, slow(1.6, R).
wolf(D) + me(E, B, L) => wolf(D1) + me(E, B, L1) @ R :- dir(D), L > 1, L1 is L - 1, D1 is (D + 2) mod 4, slow(24, R).
wolf(D) + me(_, _, 1) => wolf(D) + dead @ R :- dir(D), slow(24, R), remove(target).

% you step toward a held (or tapped) arrow, or turn to face what blocks
% you; space fires; with no one playing you stand still. A bolt is back
% every hundred seconds (0.0025 on each of four bonds).
key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
go(me(_, B, L), floor, floor, me(D, B, L), D) :- swap.
go(me(_, B, L), coin, floor, me(D, B, L), D) :- swap, gain(gold, 1).
go(me(_, B, L), X, me(D, B, L), X, D) :- cell(X), X \== floor, X \== coin.
A + X => C + Y @ R :- dir(D), key_dir(K, D), A = me(_, _, _), cell(A), go(A, X, C, Y, D), key(K, G), R = 6 * G.
me(D, B, L) + floor => me(D, B1, L) + bolt(D) @ R :- dir(D), B > 0, B1 is B - 1, key(space, G), R = 10 * G.
me(D, B, L) + X => me(D, B1, L) + X @ 0.0025 :- cell(X), B < 5, B1 is B + 1, between(1, 3, L).

color(wall, '#4a4440'). color(floor, '#17140f'). color(coin, '#17140f').
color(me(_, _, _), '#17140f'). color(dead, '#4a1010').
color(wolf(_), '#17140f'). color(bolt(_), '#17140f').

% the arrows' art points down and right (135 degrees clockwise from up), the
% wolf's to the right (90): turn/1 turns them back
icon(wall, 'delapouite/brick-wall', [color('#7d756c')]).
icon(coin, 'delapouite/two-coins', [color('#f2c14e')]).
icon(me(D, _, _), 'lorc/arrowhead', [color('#7fe0ff'), face(D), turn(-135)]).
icon(dead, 'lorc/dread-skull', [color('#ff8080')]).
icon(wolf(D), 'lorc/wolf-head', [color('#d9a3ff'), face(D), turn(-90)]).
icon(bolt(D), 'lorc/barbed-arrow', [color('#fff2a8'), face(D), turn(-135)]).

% --- game layer ---------------------------------------------------------

character(delver, me(0, 5, 3)).
spawn(delver, X, Y) :- member(X-Y, [3-3, 4-3, 3-4, 4-4]).
sight(me(_, _, _), 8).
remember(me(_, _, _)).
view(me(_, _, _), 9).
transparent(floor). transparent(coin). transparent(me(_, _, _)).
transparent(wolf(_)). transparent(bolt(_)). transparent(dead).

meter(gold, stock(0, 0, 999)).
meter(left, count(coin)).
meter(score, stock(0, 0, 99999)).
show(gold, number(2), 'GOLD', top_left).
show(score, number(4), 'SCORE', top_right).

happen(inf, world(won), 20) :- count_type(coin, 0), finish('All the gold is yours').
happen(inf, terminal(lost), 20) :- self(T), removed(T), finish('The wolves got you').

% the dungeon: rooms of floor cut from rock by a fixed hash, a clear start
world_size(36, 36).
begin :- forall(( between(0, 35, X), between(0, 35, Y) ), ( site(X, Y, S), write(X, Y, S) )).
site(X, Y, S) :-
    (   ( X =:= 0 ; Y =:= 0 ; X =:= 35 ; Y =:= 35 ) -> S = wall
    ;   X =< 6, Y =< 6 -> S = floor
    ;   once(cave(X, Y, S)) ).
cave(X, Y, wall) :- ( X mod 9 =:= 0 ; Y mod 9 =:= 0 ), \+ door(X, Y).
cave(X, Y, S) :- \+ ( ( X mod 9 =:= 0 ; Y mod 9 =:= 0 ), \+ door(X, Y) ),
    H is ((X * 7919 + Y * 104729) xor (X * Y * 31)) mod 100, inside(H, X, Y, S).
door(X, Y) :- X mod 9 =:= 0, Y mod 9 >= 3, Y mod 9 =< 5.
door(X, Y) :- Y mod 9 =:= 0, X mod 9 >= 3, X mod 9 =< 5.
inside(H, _, _, wall) :- H < 8.
inside(H, _, _, coin) :- H >= 8, H < 11.
inside(H, X, Y, wolf(D)) :- H =:= 11, D is (X * 3 + Y) mod 4.
inside(H, _, _, floor) :- H > 11.
