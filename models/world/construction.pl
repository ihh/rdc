% Construction. Builders quarry adjacent rock (it becomes cave) into their
% cargo, one unit of stone at a time, and spend it walling off empty cave that
% carries another tribe's scent, so walls go up where territories meet. Walls
% are solid but not rock: geology neither copies nor fills them, and they
% crumble back to cave slowly. Walls block movement, plants and scent like
% any solid ground.
r(c(cave, p(T, builder, E, A, C), P, S), c(rock, none, none, none), c(cave, p(T, builder, E, A, C1), P, S), c(cave, none, none, none), quarry) :-
    max_cargo(M), C < M, C1 is C + 1.
r(c(cave, p(T, builder, E, A, C), P, S), c(cave, none, none, scent(T2, _)), c(cave, p(T, builder, E, A, C1), P, S), c(wall, none, none, none), build) :-
    C >= 1, T2 \== T, C1 is C - 1.
r(c(wall, none, none, none), B, c(cave, none, none, none), B, wall_decay).
