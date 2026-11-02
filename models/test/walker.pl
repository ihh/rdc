% Biased walkers: a walker prefers direction 0 (east, on every topology) with
% weight 3 over the others (weight 1), and moves into empty neighbours at rate
% 1 per bond. Compile with --topology=vn|hex|moore.
cell(e). cell(w).
dir(w, 0, 3).
r(w, e, e, w, 1.0).
