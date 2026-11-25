% Life, synchronous (tests/test_tally.mjs): the site reactions of
% models/test/life.pl, applied to every cell at once once a time unit
% (sweep/1), on the old board: classic Life, generation by generation.
world(moore).
cell(dead). cell(alive).
r(dead, alive, 1.0) :- tally(alive, 3).
r(alive, dead, 1.0) :- tally(alive, N), ( N < 2 ; N > 3 ).
sweep(1).
color(dead, '#101418'). color(alive, '#e8f0ff').
init(dead, 3). init(alive, 1).
