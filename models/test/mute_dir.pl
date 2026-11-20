% dir/3 weights all zero: a never initiates, so its decay rule never fires,
% while b decays at 4 per unit time. Mean field: p_a constant, p_b(t) =
% p_b(0) exp(-4t) (tests/test_meanfield.py).
cell(a). cell(b). cell(e).
dir(a, _, 0).
r(a, X, e, X, 1.0).
r(b, X, e, X, 1.0).
init(a, 1). init(b, 1). init(e, 2).
