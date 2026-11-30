% A declared clock's mean may not follow a basis function (rd_clock):
% rejected with clock_depends_on_time_basis.
cell(a). cell(b).
time_basis(day, T, sinusoidal(T, 10, 0)).
clock(a, 10, M) :- basis(day, G), M = 1 + G.
a => b @ 1.0.
