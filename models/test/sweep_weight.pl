% A sweep with a finite weight (tests/test_tally.mjs): each sweep turns an a
% into b with probability 1 - exp(-0.5), a synchronous probabilistic update.
cell(a). cell(b).
r(a, b, 1.0).
sweep(1, 0.5).
