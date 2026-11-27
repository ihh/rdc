% A clocked walker that moves only along its heading (tests/test_clock_sat.mjs):
% rate 10 on that bond and nothing on the others, on a clock of mean 0.1. The
% sum over the bonds, 10, times the mean is 1, so the walker cannot saturate
% and keeps the single-bond ring, which picks the heading's bond in proportion
% to its bound: a step on every ring, as regular as the clock (shape 30).
cell(empty). cell(w(D)) :- direction(D).
r(w(D), empty, empty, w(D), 10.0, D).
clock(w(_), 30, 0.1).
