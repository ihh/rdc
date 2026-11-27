% Photons (tests/test_photons.mjs): particles with a velocity that travel,
% with asynchronous updates, in a straight line until they meet a wall,
% stall there to scan the obstacle, and bounce off it. On the Moore world
% (directions clockwise from east: 0 east, 1 south-east, 2 south, ...).
%
% A photon ph(D) steps into the empty cell in its direction D. Meeting a
% wall, it stalls: stall(D), and st(D, L) once it has looked on one side
% of the blocked direction and found L (w wall, o open). It scans with two
% pair reactions: first the cell anticlockwise of D, then
% the one clockwise (D -/+ 1 for a diagonal heading, its two orthogonal
% components; D -/+ 2 for an orthogonal heading, the cells at right angles),
% and the second scan sends it off. A wall on the anticlockwise side only
% means the surface faces that way round: it turns by two directions
% clockwise (D + 2: a photon heading north-east under a ceiling leaves
% south-east); a wall on the clockwise side only, by two anticlockwise; a
% wall on both sides or neither (a corner, or the tip of a lone wall
% cell), it reverses (D + 4). Photons do not pass through one another: one
% waits for the cell ahead to clear.
world(moore).
cell(empty). cell(wall).
cell(ph(D)) :- direction(D).
cell(stall(D)) :- direction(D).
cell(st(D, L)) :- direction(D), member(L, [w, o]).

speed(4.0).          % steps per unit time
scan(40.0).          % a scan is quick: the stall is brief

turn(D, K, E) :- E is (D + K) mod 8.
% the cells a stalled photon scans, anticlockwise and clockwise
sides(D, L, R) :- ( D mod 2 =:= 1 -> K = 1 ; K = 2 ), turn(D, -K, L), turn(D, K, R).
seen(X, S) :- ( X == wall -> S = w ; S = o ).
bounce(D, L, R, E) :-
    (   L == w, R == o -> turn(D, 2, E)
    ;   L == o, R == w -> turn(D, -2, E)
    ;   turn(D, 4, E) ).

% travel, and meeting a wall
r(ph(D), empty, empty, ph(D), V, D) :- speed(V).
r(ph(D), wall, stall(D), wall, V, D) :- speed(V).
% the scan: the anticlockwise side, then the clockwise side and away
r(stall(D), X, st(D, L), X, S, Dir) :- scan(S), sides(D, Dir, _), seen(X, L).
r(st(D, L), X, ph(E), X, S, Dir) :- scan(S), sides(D, _, Dir), seen(X, R), bounce(D, L, R, E).

color(empty, '#0b1018'). color(wall, '#5a534b'). color(ph(_), '#ffd36b'). color(stall(_), '#ff8a5c'). color(st(_, _), '#ff8a5c').
