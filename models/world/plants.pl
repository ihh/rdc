% Plants seed on cave floor next to fertile rock and spread at most
% max_spread/1 steps from a source (the distance is inherited, never reset,
% so spread is bounded). Stock regrows up to max_stock/1.
r(c(cave, O, none), c(fertile, none, none), c(cave, O, plant(0, 0)), c(fertile, none, none), seed).
r(c(cave, O, plant(D, S)), c(cave, O2, none), c(cave, O, plant(D, S)), c(cave, O2, plant(D1, 0)), spread) :-
    max_spread(M), D < M, D1 is D + 1.
r(c(cave, O, plant(D, S)), B, c(cave, O, plant(D, S1)), B, regrow) :- max_stock(M), S < M, S1 is S + 1.
r(c(cave, O, plant(_, _)), B, c(cave, O, none), B, wither).
