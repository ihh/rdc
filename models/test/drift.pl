% Static drift (tests/test_drift.mjs, tests/test_viewer_drift.mjs): movers
% whose motion lib/rd_drift.pl predicts from the rules, for the viewer's
% camera. On the Moore world (directions clockwise from east, y down).
world(moore).
cell(floor). cell(wall).
cell(w(P)) :- between(0, 23, P).                        % a walker on a line of slope 7:24
cell(b(A, T)) :- direction(A), member(T, [0, 1, 7]).    % a Bresenham projectile, as Pipeline's bres
cell(v(D)) :- direction(D).                             % a walker that veers at random
cell(me).                                               % a walker on the arrow keys

% w(P): phase P of a program of 24 moves, 7 north-east and 17 east, spread
% as a line drawn on a grid spreads them; it steps on the beat of its clock
rise(P) :- between(0, 23, P), P1 is P + 1, (P1 * 7) // 24 > (P * 7) // 24.
w_dir(P, 7) :- rise(P).
w_dir(P, 0) :- between(0, 23, P), \+ rise(P).
w(P) + floor => floor + w(P2) @ 100 :- w_dir(P, D), dir(D), P2 is (P + 1) mod 24, swap.
clock(w(_), 1000, 0.15).

% b(A, T): steps A next, then A + T (T = 0, 1 or 7 eighths of a turn), and
% turns back at a wall
b(A, T) + floor => floor + b(B, T2) @ 8 :- dir(A), B is (A + T) mod 8, T2 is (8 - T) mod 8.
b(A, T) + wall => b(B, T) + wall @ 8 :- dir(A), B is (A + 4) mod 8.

% v(D): steps ahead at 4 and turns an eighth either way at 1
v(D) + floor => floor + v(D) @ 4 :- dir(D).
v(D) => v(L) @ 1 :- L is (D + 1) mod 8.
v(D) => v(R) @ 1 :- R is (D + 7) mod 8.

% me: an arrow held steps it that way at 10
key_dir(right, 0). key_dir(down, 2). key_dir(left, 4). key_dir(up, 6).
me + floor => floor + me @ R :- key_dir(K, D), dir(D), swap, key(K, G), R = 10 * G.

character(walker, w(0)).
view(w(_), 8).                                          % (a view, so the camera follows it)
spawn(walker, 8, 48).
world_size(64, 64).
