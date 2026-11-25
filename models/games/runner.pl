% Runner: fly a ship through a cave that scrolls past (scroll/2). The cave
% ahead is written from a strip just before it comes into view (strip_size/1,
% strip_cell/3), so it goes on for ever. Keep up with the camera, dodge the
% drones that fly at you (a reaction calling their action), shoot them with space,
% and pick up gems.

cell(empty). cell(rock). cell(gem). cell(ship). cell(got). cell(wreck). cell(boom).
cell(drone(D)) :- direction(D).
cell(shot(D)) :- direction(D).

% shots fly straight and break the first drone they reach
dir(shot(D), D, 1). dir(shot(_), _, 0).
dir(drone(D), D, 1). dir(drone(_), _, 0).
r(shot(D), empty, empty, shot(D), 6.0).
r(shot(_), drone(_), empty, boom, 6.0).
r(shot(_), X, empty, X, 6.0) :- cell(X), X \= empty, X \= drone(_).
% a drone that reaches the ship wrecks it
r(drone(D), ship, drone(D), wreck, 8.0).

color(empty, '#0b1018'). color(rock, '#3d4652'). color(gem, '#0b1018'). color(ship, '#0b1018').
color(got, '#0b1018'). color(wreck, '#4a1010'). color(boom, '#0b1018').
color(drone(_), '#0b1018'). color(shot(_), '#0b1018').
icon(rock, 'lorc/rock', '#6b7684').
icon(gem, 'lorc/cut-diamond', '#7fd4ff').
icon(ship, 'lorc/arrowhead', '#9ef0a0').
icon(got, 'lorc/arrowhead', '#9ef0a0').
icon(wreck, 'lorc/dread-skull', '#ff8080').
icon(boom, 'lorc/sword-wound', '#ffb060').
icon(drone(_), 'lorc/spark-spirit', '#e07ae6').
icon(shot(_), 'lorc/barbed-arrow', '#fff2a8').
rotate(ship, 0, -135). rotate(got, 0, -135).      % the arrows' art points down and right
rotate(shot(D), D, -135) :- direction(D).

% --- game layer ---------------------------------------------------------

scroll(0, 2.0).                         % east, two cells per unit of time
view(player, 7).

action(go(D), D, ship, empty, empty, ship, follow) :- direction(D).
action(go(D), D, ship, gem, empty, got, follow) :- direction(D).
action(fly, D, drone(D), empty, empty, drone(D), follow) :- direction(D).
r(A, B, C, D, 0.75) :- A = drone(_), action(fly, _, A, B, C, D, _).   % 3 a unit, toward the heading
action(fire, 0, ship, empty, ship, shot(0), stay).
cost(fire, shots, 1).
palette(_) :- fail.

key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
key(K, go(D), D, all([latest([up, down, left, right]), repeat(150, 70)])) :- key_dir(K, D).
key(space, fire, 0, pressed).

cursor(player, first(ship)).
meter(gems, stock(0, 0, 999)).
meter(score, stock(0, 0, 99999)).
meter(shots, stock(4, 0, 4)).
refill(shots, 1.0).
receipt(got, gems, 1, ship).
receipt(boom, score, 10, empty).
show(gems, number(3), 'GEMS', top_left).
show(score, number(4), 'SCORE', top_right).
show(shots, pips(4, '#fff2a8'), 'SHOTS', bottom_right).
over(lose, under(player, wreck), 'A drone got you').
over(lose, offscreen(player), 'Left behind by the camera').

% --- the cave -----------------------------------------------------------
% A ceiling and a floor that wander every four columns, with gems and drones
% (flying west) in between. The level and the strip use the same function.
level_size(24, 24).
level_cell(6, 12, ship).
level_cell(X, Y, empty) :- X < 10, Y > 7, Y < 17.
level_cell(X, Y, S) :- cave(X, Y, S).
strip_size(96).
strip_cell(U, V, S) :- cave(U, V, S).

cave(U, V, rock) :- ceiling(U, C), V =< C.
cave(U, V, rock) :- ground(U, F), V >= F.
cave(U, V, S) :- ceiling(U, C), ground(U, F), V > C, V < F,
    H is (U * 7919 + V * 104729 + U * V * 13) mod 97, inside(H, S).
ceiling(U, C) :- C is 5 + ((U // 4) * 7919) mod 4.
ground(U, F) :- F is 19 - ((U // 4) * 104729) mod 4.
inside(H, gem) :- H < 3.
inside(H, drone(2)) :- H =:= 3.
inside(H, rock) :- H =:= 4.
inside(H, empty) :- H > 4.
