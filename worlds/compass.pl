% Compass: a Moore lattice whose directions have names (north is up), with
% rotation and opposition.
neighbours([d(1,0), d(1,1), d(0,1), d(-1,1), d(-1,0), d(-1,-1), d(0,-1), d(1,-1)]).
boundary(periodic, periodic).
exports([compass/2, is_next_dir/2, is_opposite/2]).
compass(D, Name) :- direction(D), nth0(D, [east, southeast, south, southwest, west, northwest, north, northeast], Name).
is_next_dir(L, R) :- num_dirs(N), direction(L), R is (L + 1) mod N.
is_opposite(O, D) :- num_dirs(N), direction(D), O is (D + N // 2) mod N.
