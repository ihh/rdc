% A stamp tool written with paint/3 (tests/test_game.mjs): placing a block
% stamps a plus of five blocks, if every cell of it is empty, and spends one
% from a stock of two; the painting primitives (overwrites/2, supply/3) are
% not used.
cell(empty). cell(block).
r(block, block, block, block, 0.0).          % (a model needs a reaction; this one never fires)
world_size(16, 16).
palette(block).
meter(stamps, stock(2, 0, 2)).
plus(0, 0). plus(1, 0). plus(-1, 0). plus(0, 1). plus(0, -1).
paint(X, Y, block) :-
    forall(plus(DX, DY), ( X1 is X + DX, Y1 is Y + DY, read(X1, Y1, empty) )),
    gain(stamps, -1),
    forall(plus(DX, DY), ( X1 is X + DX, Y1 is Y + DY, write(X1, Y1, block) )).
