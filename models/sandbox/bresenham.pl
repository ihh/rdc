% sandbox: bresenham
% title: Line followers
% about: Particles that travel in straight lines, including slopes of 1:2 and 2:1, and bounce off anything that is not empty.
% label: bl_stepper = line follower
%
% Line followers (models/test/bresenham.pl): bl(go, A, T) takes step A next
% (Moore directions, clockwise from east), and T is the turn from A to the
% step after, in eighths of a circle clockwise (0, 1 or 7). A move steps
% into the empty cell in direction A and becomes bl(go, A + T, -T), mod 8.
% With T = 0 it goes straight; otherwise it alternates an orthogonal and a
% diagonal step and follows a line of slope 1:2 or 2:1: 8 + 2 * 8 = 24
% programs. Meeting anything else (a wall, a monomer, the player, a photon,
% another line follower) it reflects the whole program and keeps its
% phase. On an orthogonal step it reflects at once in the surface square to
% that step. On a diagonal step it stalls, bl(stall, A, T), and scans the
% step's two orthogonal components with two pair reactions, as a photon
% does (bl(open, A, T) or bl(seen, A, T) after the first): something on one
% side only is a flat surface along the other side, and it negates the
% component across it; both sides or neither, it reverses. A mirror
% reverses the turn and a reversal keeps it. No reaction makes or destroys
% a line follower, so their number is conserved. (Every kind shares one
% skeleton, bl(Kind, A, T), a product of its fields, which keeps the
% world's skeletons few and its tables small; see core.pl. Stalled kinds
% with an orthogonal step are never reached.)
cell(bl(K, A, T)) :- member(K, [go, stall, open, seen]), direction(A), member(T, [0, 1, 7]).
core_thing(bl(_, _, _)).

bl_speed(5.0).        % steps a second
bl_scan(40.0).        % a scan is quick: the stall is brief

% (each reaction calls few helpers: the compiler weighs unfolding every
% helper call, which costs compile time in the full module set)
bl_turn(T) :- member(T, [0, 1, 7]).
bl_move(A, T, B, T2) :- direction(A), bl_turn(T), B is (A + T) mod 8, T2 is (8 - T) mod 8.
bl_square(A, T, A2, T2) :- direction(A), A mod 2 =:= 0, bl_turn(T), A2 is (A + 4) mod 8, T2 is (8 - T) mod 8.
bl_diagonal(A) :- direction(A), A mod 2 =:= 1.
bl_left(A, L) :- bl_diagonal(A), L is (A + 7) mod 8.
% the second scan, in direction R: the first found Ls and the second Rs
% (w something, o open); a surface along R takes A to A + 2, along L to
% A - 2, and otherwise A reverses
bl_off(A, T, Ls, Rs, R, A2, T2) :-
    bl_diagonal(A), bl_turn(T), R is (A + 1) mod 8,
    (   Ls == w, Rs == o -> A2 is (A + 2) mod 8, T2 is (8 - T) mod 8
    ;   Ls == o, Rs == w -> A2 is (A + 6) mod 8, T2 is (8 - T) mod 8
    ;   A2 is (A + 4) mod 8, T2 = T ).

% travel
bl(go, A, T) + empty => empty + bl(go, B, T2) @ V :- dir(A), bl_speed(V), bl_move(A, T, B, T2).
% meeting something on an orthogonal step: reflect at once
bl(go, A, T) + X => bl(go, A2, T2) + X @ V :- dir(A), core_thing(X), bl_speed(V), bl_square(A, T, A2, T2).
% meeting something on a diagonal step: stall, and scan both components;
% o for open (empty), w for anything else
bl(go, A, T) + X => bl(stall, A, T) + X @ V :- dir(A), core_thing(X), bl_speed(V), bl_diagonal(A).
bl(stall, A, T) + empty => bl(open, A, T) + empty @ S :- dir(L), bl_scan(S), bl_left(A, L).
bl(stall, A, T) + X => bl(seen, A, T) + X @ S :- dir(L), core_thing(X), bl_scan(S), bl_left(A, L).
bl(open, A, T) + empty => bl(go, A2, T2) + empty @ S :- dir(R), bl_scan(S), bl_off(A, T, o, o, R, A2, T2).
bl(open, A, T) + X => bl(go, A2, T2) + X @ S :- dir(R), core_thing(X), bl_scan(S), bl_off(A, T, o, w, R, A2, T2).
bl(seen, A, T) + empty => bl(go, A2, T2) + empty @ S :- dir(R), bl_scan(S), bl_off(A, T, w, o, R, A2, T2).
bl(seen, A, T) + X => bl(go, A2, T2) + X @ S :- dir(R), core_thing(X), bl_scan(S), bl_off(A, T, w, w, R, A2, T2).

color(bl(_, _, _), '#0b1018').
icon(bl(go, _, 0), 'delapouite/plain-circle', [color('#a8e8ff'), scale(0.5)]).            % straight
icon(bl(go, _, T), 'delapouite/plain-circle', [color('#8fe3a0'), scale(0.5)]) :- T \== 0.  % a slope of 1:2 or 2:1
icon(bl(K, _, _), 'delapouite/plain-circle', [color('#ff8a5c'), scale(0.5)]) :- K \== go.   % stalled, scanning

% painting: a line follower with a random program on each empty cell the
% brush covers
paint(bl_stepper, X, Y) :- read(X, Y, empty), bl_random(A, T), write(X, Y, bl(go, A, T)).
bl_random(A, T) :- random_between(0, 7, A), random_between(0, 2, I), nth0(I, [0, 1, 7], T).

% a new world: a dozen line followers, programs at random
begin :- forall(between(1, 12, _), ( core_spot(1, 1, X, Y) -> bl_random(A, T), write(X, Y, bl(go, A, T)) ; true )).
