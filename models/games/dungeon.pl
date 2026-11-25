% Dungeon: a turn-based crawl. Your cell has a clock (a quarter of a time unit,
% nearly regular); at each of its updates the world waits for your key
% (turns/1), and between them it plays out at a fifth of real speed (sim_rate/1),
% so you can watch bolts fly.
% You see what is in your line of sight (sight/2, transparent/1) and remember
% what you have seen. Arrow keys move and turn you; space fires a bolt the
% way you face, but only with a wolf in a clear line (a ray/2 guard), from a
% stock of five. Wolves prowl along their heading (a reaction calling their action)
% and bite what they face. Collect the coins. Icons turn with their heading
% (rotate/3).

cell(wall). cell(floor). cell(coin).
cell(me(D)) :- direction(D).            % you, facing D
cell(got(D)) :- direction(D).           % you, on the coin you just took
cell(dead).
cell(wolf(D)) :- direction(D).
cell(bolt(D)) :- direction(D).
cell(kill).                             % a wolf a bolt just hit (a receipt)

% bolts fly straight, kill the first wolf, and stop at anything else
dir(bolt(D), D, 1). dir(bolt(_), _, 0).
dir(wolf(D), D, 1). dir(wolf(_), _, 0).          % wolves act toward their heading
r(bolt(D), floor, floor, bolt(D), 30.0).
r(bolt(_), wolf(_), floor, kill, 30.0).
r(bolt(_), X, floor, X, 30.0) :- cell(X), X \= floor, X \= wolf(_).

% wolves turn now and then, and bite the player they face
r(wolf(D), X, wolf(E), X, 0.4) :- cell(X), direction(E), E \== D.
r(wolf(D), me(_), wolf(D), dead, 6.0).

color(wall, '#4a4440'). color(floor, '#17140f'). color(coin, '#17140f').
color(me(_), '#17140f'). color(got(_), '#17140f'). color(dead, '#4a1010').
color(wolf(_), '#17140f'). color(bolt(_), '#17140f'). color(kill, '#17140f').

icon(wall, 'delapouite/brick-wall', '#7d756c').
icon(coin, 'delapouite/two-coins', '#f2c14e').
icon(me(_), 'lorc/arrowhead', '#7fe0ff').
icon(got(_), 'lorc/arrowhead', '#7fe0ff').
icon(dead, 'lorc/dread-skull', '#ff8080').
icon(wolf(_), 'lorc/wolf-head', '#d9a3ff').
icon(bolt(_), 'lorc/barbed-arrow', '#fff2a8').
icon(kill, 'lorc/sword-wound', '#ff6060').
% the arrows' art points down and right (135 degrees clockwise from up), the
% wolf's to the right (90): the third argument turns them back
rotate(me(D), D, -135) :- direction(D).
rotate(got(D), D, -135) :- direction(D).
rotate(wolf(D), D, -90) :- direction(D).
rotate(bolt(D), D, -135) :- direction(D).

% --- game layer ---------------------------------------------------------

turns(player).                          % the world waits for you at each of your updates
clock(me(_), 30, 0.25).                 % ... which come every quarter of a time unit or so
sim_rate(0.2).                          % and the time between plays out at a fifth of real speed

action(go(D), D, me(E), floor, floor, me(D), follow) :- direction(D), direction(E).
action(go(D), D, me(E), coin, floor, got(D), follow) :- direction(D), direction(E).
action(go(D), D, me(E), X, me(D), X, stay) :- direction(D), direction(E), cell(X).   % blocked: turn to face it
action(prowl, D, wolf(D), floor, floor, wolf(D), follow) :- direction(D).
r(A, B, C, D, 0.375) :- A = wolf(_), action(prowl, _, A, B, C, D, _).   % 1.5 a unit, all on the heading's bond

action(fire, D, me(D), floor, me(D), bolt(D), stay) :- direction(D).
cost(fire, bolts, 1).
palette(_) :- fail.
heading(me(D), D) :- direction(D).

key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
key(K, go(D), D, all([latest([up, down, left, right]), repeat(220, 110)])) :- key_dir(K, D).
key(space, fire, own, all([pressed, ray(12, wolf(_))])).

cursor(player, first(me(_))).
sight(player, 8).
remember(player).
view(player, 9).
transparent(floor). transparent(coin). transparent(me(_)). transparent(got(_)).
transparent(wolf(_)). transparent(bolt(_)). transparent(kill). transparent(dead).

meter(gold, stock(0, 0, 999)).
meter(left, count(coin)).
meter(score, stock(0, 0, 99999)).
meter(lives, stock(3, 0, 3)).
meter(bolts, stock(5, 0, 5)).
refill(bolts, 0.05).
receipt(got(D), gold, 1, me(D)).
receipt(kill, score, 10, floor).
lives(player, lives).
respawn(player, dead, floor, me(0), start).
show(gold, number(2), 'GOLD', top_left).
show(score, number(4), 'SCORE', top_right).
show(lives, pips(3, '#7fe0ff'), 'LIVES', bottom_left).
show(bolts, pips(5, '#fff2a8'), 'BOLTS', bottom_right).

over(lose, under(player, dead), 'The wolves got you').
over(win, meter(left, eq, 0), 'All the gold is yours').

% the dungeon: rooms of floor cut from rock by a fixed hash, a clear start
level_size(36, 36).
level_cell(X, Y, wall) :- ( X =:= 0 ; Y =:= 0 ; X =:= 35 ; Y =:= 35 ).
level_cell(3, 3, me(0)).
level_cell(X, Y, floor) :- X =< 6, Y =< 6.
level_cell(X, Y, S) :- cave(X, Y, S).
cave(X, Y, wall) :- ( X mod 9 =:= 0 ; Y mod 9 =:= 0 ), \+ door(X, Y).
cave(X, Y, S) :- \+ ( ( X mod 9 =:= 0 ; Y mod 9 =:= 0 ), \+ door(X, Y) ),
    H is ((X * 7919 + Y * 104729) xor (X * Y * 31)) mod 100, inside(H, X, Y, S).
door(X, Y) :- X mod 9 =:= 0, Y mod 9 >= 3, Y mod 9 =< 5.
door(X, Y) :- Y mod 9 =:= 0, X mod 9 >= 3, X mod 9 =< 5.
inside(H, _, _, wall) :- H < 8.
inside(H, _, _, coin) :- H >= 8, H < 11.
inside(H, X, Y, wolf(D)) :- H =:= 11, D is (X * 3 + Y) mod 4.
inside(H, _, _, floor) :- H > 11.
