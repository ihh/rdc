% Food-web reactions generated from tables, on a two-layer cell c(Plant,
% Animal): Plant is bare or a plant species, Animal is none or an animal
% species, so animals walk over plants. A web defines plant/2 and animal/2
% (name and colour) and the tables below; a table it does not use needs one
% placeholder fact naming the atom none, which is not a species, so its
% clause never fires.
%
% Rates are per oriented bond, like every rate in this language: a
% spontaneous event (dies, wilts) at rate R happens at k*R per cell.
%
%   spreads(P, R)          plant P seeds an adjacent bare cell
%   wilts(P, R)            plant P dies, leaving bare ground
%   grazes(H, P, R)        animal H eats the plant P under it (the cell goes
%                          bare) and gives birth on an adjacent cell with no
%                          animal: eating is reproducing (lattice
%                          Lotka-Volterra)
%   eats(Pred, Prey, R)    Pred eats an adjacent Prey; Pred's offspring takes
%                          the prey's place
%   dies(A, R)             animal A dies
%   moves(A, R)            animal A steps onto an adjacent cell with no animal
cell(c(P, A)) :- ground_cover(P), fauna(A).
ground_cover(bare).
ground_cover(P) :- plant(P, _), P \== none.
fauna(none).
fauna(A) :- animal(A, _), A \== none.

c(P, X) + c(bare, Y) => c(P, X) + c(P, Y) @ R :- spreads(P, R).
c(P, X) + B => c(bare, X) + B @ R :- wilts(P, R).
c(P, H) + c(Q, none) => c(bare, H) + c(Q, H) @ R :- grazes(H, P, R), ground_cover(Q).
c(P, X) + c(Q, Y) => c(P, X) + c(Q, X) @ R :- eats(X, Y, R), ground_cover(P), ground_cover(Q).
c(P, X) + B => c(P, none) + B @ R :- dies(X, R).
c(P, X) + c(Q, none) => c(P, none) + c(Q, X) @ R :- moves(X, R), ground_cover(P), ground_cover(Q).

color(c(bare, none), C) :- bare_color(C).
color(c(P, none), C) :- plant(P, C), P \== none.
color(c(_, A), C) :- animal(A, C), A \== none.
