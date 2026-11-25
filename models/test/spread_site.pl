% An infection written as a site reaction (tests/test_meanfield.py): a cell
% turns b at 0.5 per b neighbour; its mean field equals the pair rule's
% (models/test/spread_pair.pl), since the rate is linear in the count.
cell(a). cell(b).
r(a, b, R) :- tally(b, N), R is 0.5 * N.
r(b, a, 0.4).
init(a, 9). init(b, 1).
