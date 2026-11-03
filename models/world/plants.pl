% Plants seed on cave floor next to fertile rock and spread at most
% max_spread/1 steps from a source (the distance is inherited, never reset,
% so spread is bounded). Stock regrows up to max_stock/1.
r(c(cave, O, none, S), c(fertile, none, none, none), c(cave, O, plant(0, 0), S), c(fertile, none, none, none), seed).
r(c(cave, O, plant(D, St), S), c(cave, O2, none, U), c(cave, O, plant(D, St), S), c(cave, O2, plant(D1, 0), U), spread) :-
    max_spread(M), D < M, D1 is D + 1.
r(c(cave, O, plant(D, St), S), B, c(cave, O, plant(D, St1), S), B, regrow) :- max_stock(M), St < M, St1 is St + 1.
r(c(cave, O, plant(_, _), S), B, c(cave, O, none, S), B, wither).
