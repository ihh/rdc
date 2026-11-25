% Life, asynchronous (tests/test_tally.mjs): each cell looks at its eight
% neighbours (tally/2) at rate 1 and is born on exactly three live
% neighbours, or dies on fewer than two or more than three.
world(moore).
cell(dead). cell(alive).
r(dead, alive, 1.0) :- tally(alive, 3).
r(alive, dead, 1.0) :- tally(alive, N), ( N < 2 ; N > 3 ).
color(dead, '#101418'). color(alive, '#e8f0ff').
init(dead, 3). init(alive, 1).
