% Moore: square lattice, 8 neighbours, clockwise from east (y down).
neighbours([d(1,0), d(1,1), d(0,1), d(-1,1), d(-1,0), d(-1,-1), d(0,-1), d(1,-1)]).
boundary(periodic, periodic).
exports([is_next_dir/2, is_opposite/2, is_orthogonal/1]).
is_next_dir(L, R) :- num_dirs(N), direction(L), R is (L + 1) mod N.
is_opposite(O, D) :- num_dirs(N), direction(D), O is (D + N // 2) mod N.
is_orthogonal(D) :- offset(D, d(X, Y)), X * Y =:= 0.
