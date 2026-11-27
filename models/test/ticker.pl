% Renewal test: a counter cell whose clock rings with Gamma(10, 0.025) gaps
% (mean 0.25) and a rate of 100 a bond (R = 400 on the von Neumann lattice),
% so each ring shows a transition with probability 1 - (1 + R 0.25 / 10)^-10,
% one in 10^10 short of 1; the neighbour is copied through unchanged (its
% clock is not reset). Each cell's count is then a renewal process with
% Gamma(10, 0.025) gaps.
cell(c(K)) :- between(0, 1023, K).
clock(c(_), 10, 0.25).
r(c(K), B, c(K1), B, 100.0) :- K < 1023, K1 is K + 1.
