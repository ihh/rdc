cell(w(X)) :- between(0, 100000, X).
r(w(X), w(Y), w(Y), w(X), 1.0).
cell(v(A,B,C,D,E,F,G)) :- b(A), b(B), b(C), b(D), b(E), b(F), b(G).
b(X) :- between(0, 1023, X).
