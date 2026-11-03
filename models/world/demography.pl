% Individuals forage (only with an empty neighbour, which regulates density),
% burn energy, starve, move, age, reproduce when well fed, and rarely change
% tribe. Children inherit tribe and profession.
r(c(cave, p(T, Pr, E, A)), c(cave, none), c(cave, p(T, Pr, E1, A)), c(cave, none), forage) :-
    max_energy(M), E < M, E1 is E + 1.
r(c(cave, p(T, Pr, E, A)), B, c(cave, p(T, Pr, E1, A)), B, metabolism) :- E > 0, E1 is E - 1.
r(c(cave, p(_, _, 0, _)), B, c(cave, none), B, starve).
r(c(cave, p(T, Pr, E, A)), c(cave, none), c(cave, none), c(cave, p(T, Pr, E, A)), move).
r(c(cave, p(T, Pr, E, juvenile)), B, c(cave, p(T, Pr, E, adult)), B, mature).
r(c(cave, p(T, Pr, E, adult)), B, c(cave, p(T, Pr, E, elder)), B, senesce).
r(c(cave, p(_, _, _, elder)), B, c(cave, none), B, old_age).
r(c(cave, p(T, Pr, E, adult)), c(cave, none), c(cave, p(T, Pr, E1, adult)), c(cave, p(T, Pr, 4, juvenile)), birth) :-
    E >= 8, E1 is E - 4.
r(c(cave, p(T, Pr, E, A)), B, c(cave, p(T2, Pr, E, A)), B, drift) :- tribe(T2), T2 \== T.
