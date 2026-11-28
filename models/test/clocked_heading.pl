% A clocked walker that moves only along its heading (tests/test_clock_sat.mjs):
% rate 500 on that bond and nothing on the others, after a delay of mean
% 0.1 (shape 30). It steps about 2 ms after each delay ends: ten steps a
% second, as regular as the delay.
cell(empty). cell(w(D)) :- direction(D).
r(w(D), empty, empty, w(D), 500.0, D).
clock(w(_), 30, 0.1).
