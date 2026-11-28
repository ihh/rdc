% Decay with a declared exponential clock (tests/test_clock.mjs): entering a
% waits an Exp(R) delay (clock/2: mean 1/(deg M), M = 0.3 a bond, so R =
% 0.3 deg), then decays at rate R, so a cell is still a at t with
% probability exp(-R t) (1 + R t), the Erlang(2, R) tail.
cell(a). cell(b).
clock(_, 1).
r(a, X, b, X, 0.3).
