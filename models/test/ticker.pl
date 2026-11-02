% Renewal test: every attempt of a counter cell fires (rate 1 per bond, mean
% wait 0.25 on the von Neumann lattice, so r*deg*mean = 1), and the neighbour
% is copied through unchanged (its clock is not reset). Each cell's count is
% then a renewal process with Gamma(10, 0.025) gaps.
cell(c(K)) :- between(0, 1023, K).
clock(c(_), 10, 0.25).
r(c(K), B, c(K1), B, 1.0) :- K < 1023, K1 is K + 1.
