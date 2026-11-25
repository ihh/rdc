% Life, synchronous (tests/test_tally.mjs): the site reactions of
% models/test/life.pl with rates on a spike basis, spike(1): at each spike
% every cell moves at once, from the board as it was just before it, and an
% infinite coefficient makes the move certain. Classic Life, generation by
% generation.
world(moore).
cell(dead). cell(alive).
time_basis(generation, _, spike(1)).
r(dead, alive, R) :- tally(alive, 3), basis(generation, G), R = inf * G.
r(alive, dead, R) :- tally(alive, N), ( N < 2 ; N > 3 ), basis(generation, G), R = inf * G.
color(dead, '#101418'). color(alive, '#e8f0ff').
init(dead, 3). init(alive, 1).
