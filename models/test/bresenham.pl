% Bresenham line-followers (tests/test_bresenham.mjs): particles that, like
% the photons (photons.pl), travel in straight lines with asynchronous
% steps and bounce off walls, but whose lines include the slopes 1:2 and
% 2:1. On the Moore world (directions clockwise from east: 0 east, 1
% south-east, 2 south, ...; odd ones are the diagonals).
%
% A stepper bl(Kind, A, T) carries a program of two single steps: A is the
% step it takes next, and T the turn from A to the step after, in eighths
% of a circle clockwise (0, 1 or 7). A move steps into the empty cell in
% direction A, takes the next step as its new A and negates the turn:
% bl(go, A, T) becomes bl(go, A + T, -T), all mod 8. With T = 0 the
% stepper goes straight along one of the 8 directions. With T = 1 or 7 it
% alternates two adjacent directions, one orthogonal and one diagonal
% (east then north-east, say: A = 0, T = 7), and follows a line of slope
% 1:2 or 2:1. There are 8 such cycles, each in two phases, so 8 + 2 * 8 =
% 24 programs in all.
%
% A bounce reflects the whole program, so the cycle carries on in the
% mirror image. A mirror maps A to K - A for a constant K and reverses
% every turn; a reversal (both components negated) adds 4 to A and keeps
% the turn. Meeting anything that is not empty (a wall or another stepper)
% on an orthogonal step, the stepper reflects at once in the surface
% square to that step: blocked going east or west it negates the x
% component of both steps, going north or south the y component. Blocked
% on a diagonal step it stalls, bl(stall, A, T), and scans the step's two
% orthogonal components with two pair reactions, as a photon does: first
% the anticlockwise one, giving bl(open, A, T) or bl(seen, A, T), then the
% clockwise one, which sends it off. Something on one side only is a flat
% surface running along the other side, and the stepper negates the
% component across it (blocked going north-east with a wall to the north,
% it negates y); something on both sides or neither (a corner, or the tip
% of an obstacle) reverses both components. The blocked step is replaced
% by its reflection and taken next, so the phase is kept: east, north-east,
% east, then north-east blocked by a ceiling, goes on south-east, east,
% south-east. Reflections map adjacent directions to adjacent ones, so a
% bounce never leaves the 24 programs. Every surface is treated as
% vertical or horizontal: where a photon turns off a diagonal staircase, a
% stepper reflects off the cell it met as off a flat wall or a corner.
%
% The kinds and fields form a product (4 kinds, 8 steps, 3 turns), which
% keeps the compiled tables small; stalled kinds with an orthogonal step
% are legal states that no reaction reaches.
world(moore).
cell(empty). cell(wall).
cell(bl(K, A, T)) :- member(K, [go, stall, open, seen]), direction(A), member(T, [0, 1, 7]).

speed(4.0).          % steps per unit time
scan(40.0).          % a scan is quick: the stall is brief

% the things a stepper bounces off, by skeleton
thing(wall). thing(bl(_, _, _)).

turn(T) :- member(T, [0, 1, 7]).
% a move: the next step, and the turn negated
move(A, T, B, T2) :- direction(A), turn(T), B is (A + T) mod 8, T2 is (8 - T) mod 8.
% an orthogonal step A blocked: reflect in the surface square to it
square(A, T, A2, T2) :- direction(A), A mod 2 =:= 0, turn(T), A2 is (A + 4) mod 8, T2 is (8 - T) mod 8.
diagonal(A) :- direction(A), A mod 2 =:= 1.
% the first scan: the anticlockwise component L of the blocked step A
left(A, L) :- diagonal(A), L is (A + 7) mod 8.
% the second scan: the clockwise component R; the first found Ls and the
% second Rs (w something, o open). A surface along R (wall on L only) is a
% mirror K = 2R, which takes A to A + 2; along L, A goes to A - 2; else a
% reversal
off(A, T, Ls, Rs, R, A2, T2) :-
    diagonal(A), turn(T), R is (A + 1) mod 8,
    (   Ls == w, Rs == o -> A2 is (A + 2) mod 8, T2 is (8 - T) mod 8
    ;   Ls == o, Rs == w -> A2 is (A + 6) mod 8, T2 is (8 - T) mod 8
    ;   A2 is (A + 4) mod 8, T2 = T ).

% travel
r(bl(go, A, T), empty, empty, bl(go, B, T2), V, A) :- speed(V), move(A, T, B, T2).
% meeting something on an orthogonal step: reflect at once
r(bl(go, A, T), X, bl(go, A2, T2), X, V, A) :- thing(X), speed(V), square(A, T, A2, T2).
% meeting something on a diagonal step: stall, and scan both components
r(bl(go, A, T), X, bl(stall, A, T), X, V, A) :- thing(X), speed(V), diagonal(A).
r(bl(stall, A, T), empty, bl(open, A, T), empty, S, L) :- scan(S), left(A, L).
r(bl(stall, A, T), X, bl(seen, A, T), X, S, L) :- thing(X), scan(S), left(A, L).
r(bl(open, A, T), empty, bl(go, A2, T2), empty, S, R) :- scan(S), off(A, T, o, o, R, A2, T2).
r(bl(open, A, T), X, bl(go, A2, T2), X, S, R) :- thing(X), scan(S), off(A, T, o, w, R, A2, T2).
r(bl(seen, A, T), empty, bl(go, A2, T2), empty, S, R) :- scan(S), off(A, T, w, o, R, A2, T2).
r(bl(seen, A, T), X, bl(go, A2, T2), X, S, R) :- thing(X), scan(S), off(A, T, w, w, R, A2, T2).

color(empty, '#0b1018'). color(wall, '#5a534b').
color(bl(go, _, 0), '#ffd36b').                        % straight along one direction
color(bl(go, _, _), '#8fe3a0').                        % a slope of 1:2 or 2:1
color(bl(_, _, _), '#ff8a5c').                         % stalled, scanning
