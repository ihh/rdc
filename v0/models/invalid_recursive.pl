% Deliberately unsupported in v0; recursive predicates belong to the later compiler.
rate(move,0.3).
reachable(X,X).
reachable(X,Z) :- linked(X,Y), reachable(Y,Z).
r(A,B,A,B,move) :- reachable(A,B).
