% A basis value may enter a rate only linearly: N * N is rejected.
time_basis(wave, T, 1 + cos(T)).
cell(a). cell(b).
r(a, X, b, X, R) :- basis(wave, N), R = 0.1 * N * N.
