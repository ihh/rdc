% Mean field with r/6 (tests/test_meanfield.py): a decays to b at 2 a unit on
% its east bond only, so 2 a unit in all; c stays.
cell(a). cell(b). cell(c).
r(a, X, b, X, 2.0, 0) :- cell(X).
init(a, 1). init(c, 3).
