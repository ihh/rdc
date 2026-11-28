% Plants seed on cave floor next to fertile rock and spread at most
% max_spread/1 steps from a source (the distance is inherited, never reset,
% so spread is bounded). Stock regrows up to max_stock/1.
% (never under a wall)
c(cave, none, none, S) + c(fertile, none, none, none) => c(cave, none, plant(0, 0), S) + c(fertile, none, none, none) @ seed.
c(cave, p(T, Pr, E, A, C), none, S) + c(fertile, none, none, none) => c(cave, p(T, Pr, E, A, C), plant(0, 0), S) + c(fertile, none, none, none) @ seed.
c(cave, O, plant(D, St), S) + c(cave, none, none, U) => c(cave, O, plant(D, St), S) + c(cave, none, plant(D1, 0), U) @ spread :- max_spread(M), D < M, D1 is D + 1.
c(cave, O, plant(D, St), S) + c(cave, p(T, Pr, E, A, C), none, U) => c(cave, O, plant(D, St), S) + c(cave, p(T, Pr, E, A, C), plant(D1, 0), U) @ spread :- max_spread(M), D < M, D1 is D + 1.
% farmers sow a unit of harvested food on a bare empty neighbour; sown plants
% regrow but do not spread
c(cave, p(T, farmer, E, A, C), P, S) + c(cave, none, none, U) => c(cave, p(T, farmer, E, A, C1), P, S) + c(cave, none, plant(M, 0), U) @ sow :- C >= 1, C1 is C - 1, max_spread(M).
c(cave, O, plant(D, St), S) + B => c(cave, O, plant(D, St1), S) + B @ regrow :- max_stock(M), St < M, St1 is St + 1.
c(cave, O, plant(_, _), S) + B => c(cave, O, none, S) + B @ wither.
