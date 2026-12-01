% A state of 71 bits (tests/test_compiler.pl): seven fields of 10 bits
% beside a tag, so the packed layout puts six in word 0 and the seventh in
% word 1. With --max-width=64 it is rejected.
cell(w(X)) :- between(0, 100000, X).
r(w(X), w(Y), w(Y), w(X), 1.0).
cell(v(A,B,C,D,E,F,G)) :- b(A), b(B), b(C), b(D), b(E), b(F), b(G).
b(X) :- between(0, 1023, X).
r(v(A,B,C,D,E,F,G), w(0), v(G,A,B,C,D,E,F), w(0), 1.0).
