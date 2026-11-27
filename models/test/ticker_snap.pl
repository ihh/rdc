% Snapshot test (tests/test_clock.mjs): the counter of ticker.pl at a rate
% of 1 a bond (R = 4 on the von Neumann lattice): a ring shows a transition
% with probability 1 - (1 + R mean / shape)^-shape = 1 - 1.1^-10 = 0.6145,
% so counts grow at that fraction of the rings.
cell(c(K)) :- between(0, 1023, K).
clock(c(_), 10, 0.25).
r(c(K), B, c(K1), B, 1.0) :- K < 1023, K1 is K + 1.
