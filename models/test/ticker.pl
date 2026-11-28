% Renewal test: a counter cell whose clock waits Gamma(10, 0.025) delays
% (mean 0.25) and then fires at 100 a bond (R = 400 on the von Neumann
% lattice), so each count's gap is Gamma(10, 0.025) + Exp(400), mean 0.2525;
% the neighbour is copied through unchanged (its clock is not reset). Each
% cell's count is a renewal process with those gaps.
cell(c(K)) :- between(0, 1023, K).
clock(c(_), 10, 0.25).
r(c(K), B, c(K1), B, 100.0) :- K < 1023, K1 is K + 1.
