cell(n(X)) :- nat(X).
nat(0).
nat(N) :- nat(M), N is M + 1.
r(n(X), B, n(X), B, 1.0).
