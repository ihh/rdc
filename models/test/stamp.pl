% A tool written in Prolog (tests/test_game.mjs): beside the built-in tool
% for block (palette/1), the palette has a tool named plus, which stamps a
% plus of five blocks if every cell of it is empty, spending one from the
% painting terminal's stock of two.
cell(empty). cell(block).
r(block, block, block, block, 0.0).          % (a model needs a reaction; this one never fires)
world_size(16, 16).
palette(block).
meter(stamps, stock(2, 0, 2)).
plus(0, 0). plus(1, 0). plus(-1, 0). plus(0, 1). plus(0, -1).
paint(plus, X, Y) :-
    forall(plus(DX, DY), ( X1 is X + DX, Y1 is Y + DY, read(X1, Y1, empty) )),
    self(T), gain(T, stamps, -1),
    forall(plus(DX, DY), ( X1 is X + DX, Y1 is Y + DY, write(X1, Y1, block) )).
% once ten blocks stand (count_type/2; an unbound pattern counts every site)
happen(inf, census, 10) :- count_type(_, 256), count_type(block, B), B >= 10, say(full).
