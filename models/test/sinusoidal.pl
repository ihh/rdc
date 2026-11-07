% Decay at 0.05 + 0.2 S with S = sinusoidal(T, 10, 0.25), which is
% (1 + cos(2 pi (t/10 - 0.25))) / 2: in [0, 1], peaking a quarter of the way
% through each period of 10. Harmonic mode; a cell survives to t with
% probability exp(-k int_0^t r).
time_basis(season, T, sinusoidal(T, 10, 0.25)).
cell(a). cell(b).
r(a, X, b, X, R) :- basis(season, S), R = 0.05 + 0.2 * S.
