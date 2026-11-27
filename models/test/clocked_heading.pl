% A clocked walker that moves only along its heading (tests/test_clock_sat.mjs):
% rate 50 on that bond and nothing on the others, on a clock of mean 0.1
% (shape 30). A ring shows the first transition since the last ring, so it
% steps with probability 1 - (1 + 50 x 0.1 / 30)^-30 = 0.99: nearly every
% ring, as regular as the clock.
cell(empty). cell(w(D)) :- direction(D).
r(w(D), empty, empty, w(D), 50.0, D).
clock(w(_), 30, 0.1).
