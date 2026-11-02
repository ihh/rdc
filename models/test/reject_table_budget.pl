cell(c(X, Y)) :- between(0, 2000, X), between(0, 2000, Y).
r(c(X, Y), B, c(Y, X), B, 1.0) :- X < Y.
