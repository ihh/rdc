% Run-and-tumble swimmers with mass, on any topology: the swimmers of
% runtumble.pl, each of mass 1, 2 or 3. A swimmer moves into an empty
% neighbour as there, and a heavier swimmer also moves past a lighter one,
% the two exchanging places (A B -> B A when mass(A) > mass(B)), at the same
% rates, so heavy swimmers push through crowds that hold light ones back.
% Heavier swimmers are drawn brighter; hue gives the heading.
cell(empty).
cell(s(M, H)) :- mass(M), direction(H).
mass(1). mass(2). mass(3).

% a move's rate: along the heading 30 times as fast as on each other bond
move_rate(H, D, R) :- num_dirs(K), ( D == H -> R is 30.0 * K / (29 + K) ; R is 1.0 * K / (29 + K) ).

r(s(M, H), empty, empty, s(M, H), R, D) :-             % into an empty neighbour
    direction(D), move_rate(H, D, R).
r(s(M, H), s(M2, H2), s(M2, H2), s(M, H), R, D) :-     % past a lighter swimmer
    M > M2, direction(D), move_rate(H, D, R).
r(s(M, H), X, s(M, H2), X, 0.01) :-                    % turn left or right (per bond)
    ( is_next_dir(H, H2) ; is_next_dir(H2, H) ).

color(empty, '#0b1622').
color(s(M, H), rgb(R, G, B)) :-                        % hue by heading, brightness by mass
    num_dirs(N), I is H * 8 // N,
    nth0(I, [[255,123,114], [255,166,87], [227,179,65], [126,231,135], [86,212,221], [121,192,255], [165,162,255], [232,162,255]], [R0, G0, B0]),
    nth1(M, [0.38, 0.66, 1.0], F),
    R is round(R0 * F), G is round(G0 * F), B is round(B0 * F).
init(empty, 70).
init(s(M, H), W) :- num_dirs(N), mass(M), direction(H), W is 10 / N.
