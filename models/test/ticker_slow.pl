% Delay test (tests/test_clock.mjs): the counter of ticker.pl at a rate of
% 1 a bond (R = 4 on the von Neumann lattice). Each count waits a
% Gamma(10, 0.025) delay (mean 0.25) and then fires at rate R, so the gaps
% are Gamma(10, 0.025) + Exp(4): mean 0.5, variance 0.00625 + 1/16.
cell(c(K)) :- between(0, 1023, K).
clock(c(_), 10, 0.25).
r(c(K), B, c(K1), B, 1.0) :- K < 1023, K1 is K + 1.
