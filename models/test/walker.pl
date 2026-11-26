% Biased walkers: a walker moves into an empty neighbour at 3 a unit to the
% east (direction 0, on every topology) and at 1 on each other bond.
% Compile with --world=vn|hex|moore.
cell(e). cell(w).
r(w, e, e, w, 3.0, 0).
r(w, e, e, w, 1.0, D) :- direction(D), D \== 0.
