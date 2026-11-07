% basis/2 is generated from time_basis/3 declarations; a model may not define it.
time_basis(wave, T, 1 + cos(T)).
basis(wave, 1).
cell(a). cell(b).
r(a, X, b, X, R) :- basis(wave, N), R = 0.1 * N.
