% X moves from a field typed {a,b} to one typed {a,b,c}: codes differ, so it
% cannot be bit-copied and must be demoted to a table key.
cell(p(X)) :- member(X, [a, b]).
cell(q(X)) :- member(X, [a, b, c]).
r(p(X), B, q(X), B, 1.0).
r(q(X), B, p(X), B, 0.5) :- X \== c.
