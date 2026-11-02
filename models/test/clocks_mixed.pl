% Several clock shapes in one model, for sampler and class-lookup tests.
cell(s(K)) :- between(0, 3, K).
clock(s(0), 0.5).
clock(s(1), 3).
clock(s(2), 25, 0.01).
% s(3): default clock(_, 1)
r(s(K), B, s(K1), B, 1.0) :- K1 is (K + 1) mod 4.
