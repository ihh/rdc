% Decay at a rate built from three declared basis functions at 1, 2 and 3
% times a base frequency: harmonic mode with K = 3. A cell survives to t
% with probability exp(-k int_0^t r).
time_basis(first, T, 1 + sin(T)).
time_basis(second, T, 1 + cos(2 * T)).
time_basis(third, T, 1 - sin(3 * T + 0.5)).
cell(a). cell(b).
r(a, X, b, X, R) :- basis(first, F), basis(second, S), basis(third, H),
    R = 0.05 + 0.03 * F + 0.02 * S + 0.01 * H.
