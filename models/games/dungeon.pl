% Dungeon: a turn-based crawl. Your cell has a clock (a turn every 1.25
% seconds or so, nearly regular); at each of its updates the world waits for
% your key (turns/1). Every rate is slowed fivefold by slow/2 (ordinary
% Prolog), so you can watch bolts fly.
% You see what is in your line of sight (sight/2, transparent/1) and remember
% what you have seen. Arrow keys move and turn you; space fires a bolt the
% way you face, from a stock of five. Wolves prowl along their heading (a reaction calling their command)
% and bite what they face. Collect the coins. Icons turn with their heading
% (rotate/3).

cell(wall). cell(floor). cell(coin).
cell(me(D)) :- direction(D).            % you, facing D
cell(dead).
cell(wolf(D)) :- direction(D).
cell(bolt(D)) :- direction(D).

% bolts fly straight, kill the first wolf, and stop at anything else
dir(bolt(D), D, 1). dir(bolt(_), _, 0).
dir(wolf(D), D, 1). dir(wolf(_), _, 0).          % wolves act toward their heading
r(bolt(D), floor, floor, bolt(D), R) :- slow(30, R).
r(bolt(_), wolf(_), floor, floor, R) :- slow(30, R), gain(score, 10).   % a kill scores 10
r(bolt(_), X, floor, X, R) :- cell(X), X \= floor, X \= wolf(_), slow(30, R).

% wolves turn now and then, and bite the player they face
r(wolf(D), X, wolf(E), X, R) :- cell(X), direction(E), E \== D, slow(0.4, R).
r(wolf(D), me(_), wolf(D), dead, R) :- slow(6, R), gain(lives, -1).

color(wall, '#4a4440'). color(floor, '#17140f'). color(coin, '#17140f').
color(me(_), '#17140f'). color(dead, '#4a1010').
color(wolf(_), '#17140f'). color(bolt(_), '#17140f').

icon(wall, 'delapouite/brick-wall', '#7d756c').
icon(coin, 'delapouite/two-coins', '#f2c14e').
icon(me(_), 'lorc/arrowhead', '#7fe0ff').
icon(dead, 'lorc/dread-skull', '#ff8080').
icon(wolf(_), 'lorc/wolf-head', '#d9a3ff').
icon(bolt(_), 'lorc/barbed-arrow', '#fff2a8').
% the arrows' art points down and right (135 degrees clockwise from up), the
% wolf's to the right (90): the third argument turns them back
rotate(me(D), D, -135) :- direction(D).
rotate(wolf(D), D, -90) :- direction(D).
rotate(bolt(D), D, -135) :- direction(D).

% --- game layer ---------------------------------------------------------

turns(player).                          % the world waits for you at each of your updates
clock(me(_), 30, 1.25).                 % ... which come every 1.25 seconds or so
slow(R0, R) :- R is R0 / 5.             % the world at a fifth of its natural speed

command(go(D), D, me(E), floor, floor, me(D)) :- direction(D), direction(E), move(player).
command(go(D), D, me(E), coin, floor, me(D)) :- direction(D), direction(E), gain(gold, 1), move(player).
command(go(D), D, me(E), X, me(D), X) :- direction(D), direction(E), cell(X).   % blocked: turn to face it
command(prowl, D, wolf(D), floor, floor, wolf(D)) :- direction(D).
r(A, B, C, D, R) :- A = wolf(_), command(prowl, _, A, B, C, D), slow(0.375, R).   % 1.5 x 1/5 a second, all on the heading's bond

command(fire, D, me(D), floor, me(D), bolt(D)) :- direction(D), gain(bolts, -1).
palette(_) :- fail.

key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
key(K, all([latest([up, down, left, right]), repeat(220, 110)]), keypress(player, go(D), D)) :- key_dir(K, D).
key(space, pressed, keypress(player, fire, D)) :- direction(D).   % fire is defined only the way you face

sight(player, 8).
remember(player).
view(player, 9).
transparent(floor). transparent(coin). transparent(me(_)).
transparent(wolf(_)). transparent(bolt(_)). transparent(dead).

meter(gold, stock(0, 0, 999)).
meter(left, count(coin)).
meter(score, stock(0, 0, 99999)).
meter(lives, stock(3, 0, 3)).
meter(bolts, stock(5, 0, 5)).
show(gold, number(2), 'GOLD', top_left).
show(score, number(4), 'SCORE', top_right).
show(lives, pips(3, '#7fe0ff'), 'LIVES', bottom_left).
show(bolts, pips(5, '#fff2a8'), 'BOLTS', bottom_right).

% a bolt back in stock every 100 seconds; the endings; and a dead player back
% at the start (twenty checks a second)
happen(inf, bolts, 0.01) :- gain(bolts, 1).
happen(inf, lost, 20) :- measure(lives, V), V =< 0, finish('The wolves got you').
happen(inf, won, 20) :- count_type(coin, 0), finish('All the gold is yours').
happen(inf, respawn, 20) :-
    locate(player, X, Y), read(X, Y, dead), write(X, Y, floor), write(3, 3, me(0)), place(player, 3, 3).

% the dungeon: rooms of floor cut from rock by a fixed hash, a clear start
world_size(36, 36).
begin :- forall(( between(0, 35, X), between(0, 35, Y) ), ( site(X, Y, S), write(X, Y, S) )).
begin :- place(player, 3, 3).
site(X, Y, S) :-
    (   ( X =:= 0 ; Y =:= 0 ; X =:= 35 ; Y =:= 35 ) -> S = wall
    ;   X =:= 3, Y =:= 3 -> S = me(0)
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

include('../lib/game.pl').   % keypress/3
