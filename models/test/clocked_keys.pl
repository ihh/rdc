% A clocked player (tests/test_clock_sat.mjs): its clock rings ten times a
% second, nearly regularly (shape 30). A held arrow at rate 10 makes the
% ring's total 10, which saturates (mean 0.1 x 10 = 1): it steps on every
% ring. Idle, it wanders at 0.5 a bond: a ring fires with probability
% 0.1 x 4 x 0.5 = 0.2. Two arrows held: every ring fires, split between them.
cell(empty). cell(me).
key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
r(me, empty, empty, me, R, Dir) :- direction(Dir), swap,
    ( key_dir(K, Dir), key(K, G), R = 10 * G ; idle(G), R = 0.5 * G ).
clock(me, 30, 0.1).
