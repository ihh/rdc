% The code lowering (lib/rd_lower.pl; tests/test_lower.mjs): a model whose
% clauses exercise what it handles, compiled with --lower=code against the
% table lowering. A pile p(K, N) holds an object K (a stone, a gem of a
% colour, a tool with a weight) and a count N. Piles trade objects with
% their neighbors: a pattern on an enumerated field (a tool's weight), an
% if-then-else on a model goal, a negation, a leaf function (value/2) and
% arithmetic on integers and doubles. A pile spreads into an empty cell by
% two solutions with one outcome (counted once), and a gem pile sheds a
% stone while its count is above one.
cell(empty).
cell(p(K, N)) :- kind(K), between(0, 3, N).
kind(stone). kind(gem(red)). kind(gem(blue)). kind(tool(pick, 1)). kind(tool(axe, 2)).
value(stone, 1).
value(gem(_), 5).
value(tool(_, W), W).
heavy(tool(_, W)) :- W >= 2.

p(K, N) + p(K2, N2) => p(K2, N3) + p(K, N4) @ R :-
    ( K2 = tool(_, W) -> N3 is min(3, N + W) ; N3 = N ),
    \+ K == K2,
    value(K, V1), value(K2, V2), N4 is max(0, N2 - 1),
    R is 0.1 * (V1 + V2) / (1 + N).
p(K, N) + p(K2, N2) => p(K, N3) + p(K2, N2) @ 0.25 :-
    ( heavy(K2) -> N3 = 0 ; N3 is N ), N > 0, \+ heavy(K).
p(K, N) + empty => empty + p(K, N) @ 0.5 :- ( true ; N >= 0 ).
p(gem(C), N) + empty => p(gem(C), N1) + p(stone, 0) @ R :- N > 1, N1 is N - 1, R is exp(-N).

color(empty, '#101418'). color(p(stone, _), '#808080'). color(p(gem(_), _), '#40c0ff'). color(p(tool(_, _), _), '#c08040').
init(empty, 4). init(p(K, 1), 1) :- kind(K).
