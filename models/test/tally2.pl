% Two tallied patterns (tests/test_tally.mjs): an a turns b at a rate set by
% its b neighbours, unless two or more neighbours are c; a b with a c
% neighbour turns c; a c turns a at a constant rate.
cell(a). cell(b). cell(c).
r(a, b, R) :- tally(b, NB), tally(c, NC), NC < 2, R is NB * NB / 4.
r(b, c, 0.5) :- tally(c, NC), NC >= 1.
r(c, a, 0.3).
color(a, '#203040'). color(b, '#f2c14e'). color(c, '#e05050').
