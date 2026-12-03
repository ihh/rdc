% A runner that faces one of the four orthogonal directions of the Moore
% world, kept to pairs of numbers that sum to 179 (180 of the 180 x 180
% products), and that walks the way it faces. Each diagonal direction
% binds the facing field to a value cell/1 forbids, so the walking clause
% cannot fire there and is left out before it is unfolded (rd_unfold,
% prune_direction/2). Finding that out is a search through the 32,400
% products of a/1 and b/1 before orth/1 fails. When the search was bounded
% by 200,000 inferences, SWI-Prolog 9.0.4 counted 229,000 for it and the
% browser's 10.1 163,000: the native compile kept the clause, unfolded
% step/2 and swap/0 in it once more, and wrote two lines in the unfolding
% report that the browser's did not (tests/test_web_compiler.mjs).
world(moore).
cell(empty).
cell(me(A, B, F)) :- a(A), b(B), sum_list([A, B], 179), orth(F).
a(A) :- between(0, 179, A).
b(B) :- between(0, 179, B).
orth(D) :- is_orthogonal(D).
step(empty, 1).
me(A, B, F) + X => X + me(A, B, F) @ R :- dir(F), step(X, R), swap.
