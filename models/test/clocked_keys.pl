% A clocked player (tests/test_clock_sat.mjs): its clock rings ten times a
% second, nearly regularly (shape 30), and each ring shows the first
% transition of the Markov chain run since the last one (rd_clock). A held
% arrow at rate 50 makes the cell's total rate R = 50, so a ring steps with
% probability 1 - (1 + R mean / 30)^-30 = 0.99: nearly every ring. Idle, it
% wanders at 0.5 a bond, R = 2, so a ring steps with probability 0.18. Two
% arrows held: nearly every ring steps, split between them.
cell(empty). cell(me).
key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
r(me, empty, empty, me, R, Dir) :- direction(Dir), swap,
    ( key_dir(K, Dir), key(K, G), R = 50 * G ; idle(G), R = 0.5 * G ).
clock(me, 30, 0.1).
