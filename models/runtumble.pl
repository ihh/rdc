% Run-and-tumble swimmers with exclusion, on any topology. A swimmer runs
% along its heading, 30 times as fast as on each other bond (with k
% neighbours, its moves total k a unit), and now and then turns one step left
% or right. Blocked swimmers stay put, so persistent
% swimmers pile up into clusters (motility-induced phase separation).
cell(empty).
cell(s(H)) :- direction(H).

r(s(H), empty, empty, s(H), R, D) :-              % move into an empty neighbour
    direction(D), num_dirs(K),
    ( D == H -> R is 30.0 * K / (29 + K) ; R is 1.0 * K / (29 + K) ).
r(s(H), X, s(H2), X, 0.01) :-                     % turn left or right (per bond)
    ( is_next_dir(H, H2) ; is_next_dir(H2, H) ).

color(empty, '#0b1622').
color(s(H), C) :-                                 % hue by heading, on any degree
    num_dirs(N), I is H * 8 // N,
    nth0(I, ['#ff7b72', '#ffa657', '#e3b341', '#7ee787', '#56d4dd', '#79c0ff', '#a5a2ff', '#e8a2ff'], C).
init(empty, 70).
init(s(H), W) :- num_dirs(N), direction(H), W is 30 / N.
