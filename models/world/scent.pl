% Tribal scent: people mark their cell with their tribe's scent at full
% strength; scent fades one level at a time, and spreads one level weaker
% into neighbouring cells whose scent is weaker or absent.
c(cave, p(T, Pr, E, A, C), P, _) + B => c(cave, p(T, Pr, E, A, C), P, scent(T, M)) + B @ mark :- max_scent(M).
c(cave, O, P, scent(T, L)) + B => c(cave, O, P, S1) + B @ fade :- ( L > 1 -> L1 is L - 1, S1 = scent(T, L1) ; S1 = none ).
c(cave, O, P, scent(T, L)) + c(cave, O2, P2, U) => c(cave, O, P, scent(T, L)) + c(cave, O2, P2, scent(T, L1)) @ waft :- L > 1, L1 is L - 1, weaker(U, L1).
weaker(none, _).
weaker(scent(_, L2), L1) :- L2 < L1.
