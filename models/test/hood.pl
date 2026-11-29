% Neighborhood rules (update_hood/6, lib/rd_hood.pl; tests/test_hood.mjs).
% A particle a hops into each empty neighbor at rate 1, as the pair rule
% a + empty => empty + a @ 1 would; and an empty cell between two b's on
% opposite sides takes them both, becoming an a at rate 0.5, which no pair
% rule can say: it reads three cells and writes three.
cell(empty). cell(a). cell(b).

% Bs and Ds list the neighbors in direction order (right, down, left, up)
update_hood(a, Bs, empty, Ds, 1.0, []) :- nth0(D, Bs, empty), replace(D, Bs, a, Ds).
update_hood(empty, Bs, a, Ds, 0.5, []) :-
    member(D-E, [0-2, 1-3]), nth0(D, Bs, b), nth0(E, Bs, b),
    replace(D, Bs, empty, Ds1), replace(E, Ds1, empty, Ds).

replace(0, [_|T], X, [X|T]).
replace(N, [H|T], X, [H|T1]) :- N > 0, N1 is N - 1, replace(N1, T, X, T1).

color(empty, '#000000'). color(a, '#ffcc33'). color(b, '#55aaff').
