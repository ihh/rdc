% Temporary immigration. Portals appear on open cave before portal_until/1;
% each sends out portal_life/1 adult foragers of its tribe, then closes.
r(c(cave, none), c(cave, none), c(cave, portal(T, L)), c(cave, none), R) :-
    tribe(T), portal_life(L), rate(portal, R0), portal_until(T0), time(Tm),
    R = R0 * max(0, min(1, T0 - Tm)).
r(c(cave, portal(T, K)), c(cave, none), c(cave, portal(T, K1)), c(cave, p(T, forager, 10, adult)), emit) :-
    K > 1, K1 is K - 1.
r(c(cave, portal(T, 1)), c(cave, none), c(cave, none), c(cave, p(T, forager, 10, adult)), emit).
