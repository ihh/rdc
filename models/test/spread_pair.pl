% The same infection as pair and unimolecular reactions (tests/test_meanfield.py).
cell(a). cell(b).
r(a, b, b, b, 0.5).
r(b, X, a, X, 0.1) :- cell(X).
init(a, 9). init(b, 1).
