% Food-web reactions generated from tables, on a three-layer cell
% c(Soil, Plant, Animal). Soil is poor or rich; Plant is bare or a plant
% species; Animal is none or an animal species, so animals walk over plants.
% A web defines plant/2 and animal/2 (name and colour) and the tables below;
% a table it does not use needs one placeholder fact naming the atom none,
% which is not a species, so its clause never fires.
%
% Rates are per oriented bond, like every rate in this language: a
% spontaneous event at rate R happens at k*R per cell.
%
% Needs and inputs:
%   spreads(P, Soil, R)    plant P seeds an adjacent bare cell whose soil is Soil
%   grazes(H, P, R)        animal H eats the plant P under it and gives birth on
%                          an adjacent cell with no animal (eating is
%                          reproducing, as in lattice Lotka-Volterra)
%   eats(Pred, Prey, R)    Pred eats an adjacent Prey; Pred's offspring takes
%                          the prey's place
% Outputs:
%   grazing leaves dung (the grazed cell's soil becomes rich); an animal's
%   death leaves a carcass (its cell's soil becomes rich); a plant that wilts
%   leaves its cell bare. Rich soil leaches back to poor.
% Other:
%   crowds(A, R)           animal A dies next to another A (self-limitation)
%   wilts(P, R), dies(A, R), moves(A, R), leaches(R)
cell(c(S, P, A)) :- soil(S), ground_cover(P), fauna(A).
soil(poor). soil(rich).
ground_cover(bare).
ground_cover(P) :- plant(P, _), P \== none.
fauna(none).
fauna(A) :- animal(A, _), A \== none.

c(S1, P, X) + c(S2, bare, Y) => c(S1, P, X) + c(S2, P, Y) @ R :- spreads(P, S2, R), soil(S1).
c(S, P, X) + B => c(S, bare, X) + B @ R :- wilts(P, R), soil(S).
c(_, P, H) + c(S2, Q, none) => c(rich, bare, H) + c(S2, Q, H) @ R :- grazes(H, P, R), soil(S2), ground_cover(Q).
c(S1, P, X) + c(S2, Q, Y) => c(S1, P, X) + c(S2, Q, X) @ R :- eats(X, Y, R), soil(S1), soil(S2), ground_cover(P), ground_cover(Q).
c(_, P, X) + B => c(rich, P, none) + B @ R :- dies(X, R), ground_cover(P).
c(_, P, X) + c(S2, Q, X) => c(rich, P, none) + c(S2, Q, X) @ R :- crowds(X, R), ground_cover(P), soil(S2), ground_cover(Q).
c(S1, P, X) + c(S2, Q, none) => c(S1, P, none) + c(S2, Q, X) @ R :- moves(X, R), soil(S1), soil(S2), ground_cover(P), ground_cover(Q).
c(rich, P, X) + B => c(poor, P, X) + B @ R :- leaches(R), ground_cover(P), fauna(X).

color(c(poor, bare, none), C) :- bare_color(poor, C).
color(c(rich, bare, none), C) :- bare_color(rich, C).
color(c(_, P, none), C) :- plant(P, C), P \== none.
color(c(_, _, A), C) :- animal(A, C), A \== none.
