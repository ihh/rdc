% A clocked player (tests/test_clock_sat.mjs): entering its state waits a
% delay of mean 0.1, nearly regular (shape 30), and the armed cell then
% fires at its rates (rd_clock). A held arrow at rate 500 fires about 2 ms
% after the delay, so the player steps about ten times a second, as
% regularly as the delay. Idle, it wanders at 0.5 a bond (R = 2): a step
% every 0.1 + 0.5 time units on average. Two arrows held: a step every
% delay, split between them.
cell(empty). cell(me).
key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
r(me, empty, empty, me, R, Dir) :- direction(Dir), swap,
    ( key_dir(K, Dir), key(K, G), R = 500 * G ; idle(G), R = 0.5 * G ).
clock(me, 30, 0.1).
