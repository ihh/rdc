% Hexagonal: axial coordinates on a sheared torus, 6 neighbours in rotational
% order starting east.
neighbours([d(1,0), d(0,1), d(-1,1), d(-1,0), d(0,-1), d(1,-1)]).
boundary(periodic, periodic).
exports([is_next_dir/2, is_opposite/2]).
is_next_dir(L, R) :- num_dirs(N), direction(L), R is (L + 1) mod N.
is_opposite(O, D) :- num_dirs(N), direction(D), O is (D + N // 2) mod N.
