% Construction. Builders with energy to spare wall off empty cave that
% carries another tribe's scent, so walls go up where territories meet. A wall
% is an occupant of a cave cell, not geology: geology rules never read it,
% and cave that fills in takes its wall with it, so geology stays autonomous
% (lumpable). Walls block movement, births and plants, and crumble slowly.
r(c(cave, p(T, builder, E, A, C), P, S), c(cave, none, _, scent(T2, _)), c(cave, p(T, builder, E1, A, C), P, S), c(cave, wall, none, none), build) :-
    T2 \== T, E >= 8, build_cost(K), E1 is E - K.
r(c(cave, wall, P, S), B, c(cave, none, P, S), B, wall_decay).
