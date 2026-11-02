% Run-and-tumble swimmers with exclusion, on any topology. A swimmer runs
% along its heading (direction weight 30 versus 1 for the others) and now and
% then turns one step left or right. Blocked swimmers stay put, so persistent
% swimmers pile up into clusters (motility-induced phase separation).
cell(empty).
cell(s(H)) :- direction(H).

dir(s(H), H, 30).                                 % run along the heading
dir(_, _, 1).                                     % default (also implied)

r(s(H), empty, empty, s(H), 1.0).                 % move into an empty neighbour
r(s(H), X, s(H2), X, 0.01) :-                     % turn left or right (per bond)
    ( is_next_dir(H, H2) ; is_next_dir(H2, H) ).

color(empty, '#0b1622').
color(s(H), C) :-                                 % hue by heading, on any degree
    num_dirs(N), I is H * 8 // N,
    nth0(I, ['#ff7b72', '#ffa657', '#e3b341', '#7ee787', '#56d4dd', '#79c0ff', '#a5a2ff', '#e8a2ff'], C).
init(empty, 70).
init(s(H), W) :- num_dirs(N), direction(H), W is 30 / N.
