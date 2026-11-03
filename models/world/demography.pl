% People live on food only. Anyone grazes from a plant on its own cell or a
% neighbour's; farmers also harvest into cargo, eat from it when hungry, and
% feed hungry neighbours (food is conserved in transfers). Individuals burn
% energy, starve, move (preferring stocked plants), age, reproduce when well
% fed, imitate professions as juveniles, and rarely change tribe.
person_cell(c(cave, p(T, Pr, E, A, C), P), T, Pr, E, A, C, P).

% graze here
r(c(cave, p(T, Pr, E, A, C), plant(D, S)), B, c(cave, p(T, Pr, E1, A, C), plant(D, S1)), B, graze) :-
    S >= 1, food_energy(F), max_energy(M), E + F =< M, E1 is E + F, S1 is S - 1.
% graze from a neighbour's plant
r(c(cave, p(T, Pr, E, A, C), P), c(cave, O, plant(D, S)), c(cave, p(T, Pr, E1, A, C), P), c(cave, O, plant(D, S1)), graze) :-
    S >= 1, food_energy(F), max_energy(M), E + F =< M, E1 is E + F, S1 is S - 1.
% farmers harvest from a neighbouring plant into cargo
r(c(cave, p(T, farmer, E, A, C), P), c(cave, O, plant(D, S)), c(cave, p(T, farmer, E, A, C1), P), c(cave, O, plant(D, S1)), harvest) :-
    S >= 1, max_cargo(M), C < M, C1 is C + 1, S1 is S - 1.
% farmers eat from cargo when hungry
r(c(cave, p(T, farmer, E, A, C), P), B, c(cave, p(T, farmer, E1, A, C1), P), B, eat_cargo) :-
    C >= 1, hungry(H), E < H, food_energy(F), E1 is E + F, C1 is C - 1.
% farmers feed a hungry neighbour
r(c(cave, p(T, farmer, E, A, C), P), c(cave, p(T2, Pr2, E2, A2, C2), P2),
  c(cave, p(T, farmer, E, A, C1), P), c(cave, p(T2, Pr2, E3, A2, C2), P2), give) :-
    C >= 1, hungry(H), E2 < H, food_energy(F), E3 is E2 + F, C1 is C - 1.
% metabolism, starvation
r(c(cave, p(T, Pr, E, A, C), P), B, c(cave, p(T, Pr, E1, A, C), P), B, metabolism) :- E > 0, E1 is E - 1.
r(c(cave, p(_, _, 0, _, _), P), B, c(cave, none, P), B, starve).
% movement: plants stay with their cell
% (the mover's fields are copied, never read, so they stay out of the table key)
r(c(cave, p(T, Pr, E, A, C), P), c(cave, none, plant(D, S)), c(cave, none, P), c(cave, p(T, Pr, E, A, C), plant(D, S)), move_to_food) :-
    S >= 1.
r(c(cave, p(T, Pr, E, A, C), P), c(cave, none, Q), c(cave, none, P), c(cave, p(T, Pr, E, A, C), Q), move) :-
    \+ stocked(Q).
stocked(plant(_, S)) :- S >= 1.
% ageing
r(c(cave, p(T, Pr, E, juvenile, C), P), B, c(cave, p(T, Pr, E, adult, C), P), B, mature).
r(c(cave, p(T, Pr, E, adult, C), P), B, c(cave, p(T, Pr, E, elder, C), P), B, senesce).
r(c(cave, p(_, _, _, elder, _), P), B, c(cave, none, P), B, old_age).
% birth: energy goes to the child
r(c(cave, p(T, Pr, E, adult, C), P), c(cave, none, Q), c(cave, p(T, Pr, E1, adult, C), P), c(cave, p(T, Pr, 4, juvenile, 0), Q), birth) :-
    E >= 10, E1 is E - 6.
% juveniles imitate an adult neighbour's profession
r(c(cave, p(T, Pr, E, juvenile, C), P), c(cave, p(T2, Pr2, E2, adult, C2), P2),
  c(cave, p(T, Pr2, E, juvenile, C), P), c(cave, p(T2, Pr2, E2, adult, C2), P2), imitate) :- Pr2 \== Pr.
% juveniles occasionally take up a different profession
r(c(cave, p(T, Pr, E, juvenile, C), P), B, c(cave, p(T, Pr2, E, juvenile, C), P), B, innovate) :-
    prof(Pr2), Pr2 \== Pr.
% tribe drift
r(c(cave, p(T, Pr, E, A, C), P), B, c(cave, p(T2, Pr, E, A, C), P), B, drift) :- tribe(T2), T2 \== T.
