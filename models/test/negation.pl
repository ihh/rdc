% Stratified negation in a guard.
cell(s(X)) :- between(0, 4, X).
blocked(2).
r(s(X), s(Y), s(Y), s(X), 1.0) :- X < Y, \+ blocked(X).
