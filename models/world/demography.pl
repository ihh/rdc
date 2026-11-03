% People live on food only. Anyone grazes from a plant on its own cell or a
% neighbour's; farmers also harvest into cargo, eat from it when hungry, and
% feed hungry neighbours (food is conserved in transfers). Individuals burn
% energy, starve, move (preferring stocked plants and their own tribe's scent,
% avoiding other tribes' scent), age, reproduce when well fed, learn a
% profession as juveniles by imitating adults in proportion to the adult's
% energy (success-biased), rarely innovate, and rarely change tribe.

% graze here
r(c(cave, p(T, Pr, E, A, C), plant(D, St), S), B, c(cave, p(T, Pr, E1, A, C), plant(D, St1), S), B, graze) :-
    St >= 1, food_energy(F), max_energy(M), E + F =< M, E1 is E + F, St1 is St - 1.
% graze from a neighbour's plant
r(c(cave, p(T, Pr, E, A, C), P, S), c(cave, O, plant(D, St), U), c(cave, p(T, Pr, E1, A, C), P, S), c(cave, O, plant(D, St1), U), graze) :-
    St >= 1, food_energy(F), max_energy(M), E + F =< M, E1 is E + F, St1 is St - 1.
% farmers harvest from a neighbouring plant into cargo
r(c(cave, p(T, farmer, E, A, C), P, S), c(cave, O, plant(D, St), U), c(cave, p(T, farmer, E, A, C1), P, S), c(cave, O, plant(D, St1), U), harvest) :-
    St >= 1, max_cargo(M), C < M, C1 is C + 1, St1 is St - 1.
% farmers eat from cargo when hungry
r(c(cave, p(T, farmer, E, A, C), P, S), B, c(cave, p(T, farmer, E1, A, C1), P, S), B, eat_cargo) :-
    C >= 1, hungry(H), E < H, food_energy(F), E1 is E + F, C1 is C - 1.
% farmers feed a hungry neighbour
r(c(cave, p(T, farmer, E, A, C), P, S), c(cave, p(T2, Pr2, E2, A2, C2), P2, S2),
  c(cave, p(T, farmer, E, A, C1), P, S), c(cave, p(T2, Pr2, E3, A2, C2), P2, S2), give) :-
    C >= 1, hungry(H), E2 < H, food_energy(F), E3 is E2 + F, C1 is C - 1.
% metabolism, starvation
r(c(cave, p(T, Pr, E, A, C), P, S), B, c(cave, p(T, Pr, E1, A, C), P, S), B, metabolism) :- E > 0, E1 is E - 1.
r(c(cave, p(_, _, 0, _, _), P, S), B, c(cave, none, P, S), B, starve).
% movement: plants and scent stay with their cell; the rate depends on
% whether the destination has a stocked plant and on its scent
r(c(cave, p(T, Pr, E, A, C), P, S), c(cave, none, Q, U), c(cave, none, P, S), c(cave, p(T, Pr, E, A, C), Q, U), R) :-
    ( stocked(Q) -> rate(move_to_food, R0) ; rate(move, R0) ),
    scent_factor(T, U, F), R is R0 * F.
stocked(plant(_, St)) :- St >= 1.
scent_factor(_, none, 1.0).
scent_factor(T, scent(T, _), F) :- rate(own_scent, F).
scent_factor(T, scent(T2, _), F) :- T2 \== T, rate(foreign_scent, F).
% ageing
r(c(cave, p(T, Pr, E, juvenile, C), P, S), B, c(cave, p(T, Pr, E, adult, C), P, S), B, mature).
r(c(cave, p(T, Pr, E, adult, C), P, S), B, c(cave, p(T, Pr, E, elder, C), P, S), B, senesce).
r(c(cave, p(_, _, _, elder, _), P, S), B, c(cave, none, P, S), B, old_age).
% birth: energy goes to the child
r(c(cave, p(T, Pr, E, adult, C), P, S), c(cave, none, Q, U), c(cave, p(T, Pr, E1, adult, C), P, S), c(cave, p(T, Pr, 4, juvenile, 0), Q, U), birth) :-
    E >= 10, E1 is E - 6.
% juveniles imitate an adult neighbour's profession, more readily the better
% fed the adult is
r(c(cave, p(T, Pr, E, juvenile, C), P, S), c(cave, p(T2, Pr2, E2, adult, C2), P2, S2),
  c(cave, p(T, Pr2, E, juvenile, C), P, S), c(cave, p(T2, Pr2, E2, adult, C2), P2, S2), R) :-
    Pr2 \== Pr, rate(imitate, R0), max_energy(M), R is R0 * E2 / M.
% juveniles occasionally take up a different profession
r(c(cave, p(T, Pr, E, juvenile, C), P, S), B, c(cave, p(T, Pr2, E, juvenile, C), P, S), B, innovate) :-
    prof(Pr2), Pr2 \== Pr.
% tribe drift
r(c(cave, p(T, Pr, E, A, C), P, S), B, c(cave, p(T2, Pr, E, A, C), P, S), B, drift) :- tribe(T2), T2 \== T.
