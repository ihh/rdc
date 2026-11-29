% A negated helper unfolded over the cell type (lib/rd_unfold.pl,
% tests/test_compiler.pl): the walker w moves into any neighbor that is not
% blocked. Unfolding \+ blocked(Y) gives one branch per alternative no fact
% of blocked/1 covers (empty and q(_, _)), so q's fields pass through
% instead of keying the table on all 256 q states.
cell(empty). cell(wall). cell(w).
cell(q(D, N)) :- member(D, [0, 1, 2, 3]), between(0, 63, N).
blocked(wall).
blocked(w).
w + Y => Y + w @ 1.0 :- \+ blocked(Y).
q(D, N) + empty => empty + q(D, N) @ 0.5.
