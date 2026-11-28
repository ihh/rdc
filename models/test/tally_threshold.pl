% A tally whose condition needs a count above 0 (tests/test_tally.mjs): the
% compiler finds a body's tallied patterns by running it, and a pattern seen
% first counts 0, so this body fails on that first pass; the pattern must
% still be found. An a with at least four x neighbors turns b.
cell(a). cell(b). cell(x). cell(o).
r(a, b, 1.0) :- tally(x, N), N >= 4.
