% step/2 has two clauses that prove the same outcome. Unfolding them into
% separate reactions would double the rate, so the unfolder must refuse.
cell(c(X)) :- between(0, 3, X).
step(X, Y) :- X < 3, Y is X + 1.
step(X, Y) :- X >= 1, X < 3, Y is X + 1.
r(c(X), B, c(Y), B, 1.0) :- step(X, Y).
