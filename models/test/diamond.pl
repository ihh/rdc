% A builder that lays the smallest closed loop (tests/test_polymers.mjs): a
% diamond of four monomers around one empty cell, bonded along its
% diagonals, on the Moore world. The start cell, go, parks as the loop's
% seed, parked(Out), and sends a builder b(K, In) north-west; the builder
% steps north-east and south-east, leaving a monomer m(In, Out) at each cell
% it leaves (bonded to the one before and to itself), and its fourth step,
% south-west, lands on the parked seed: both become monomers, closing the
% loop. The seed reacts with nothing but the returning builder, so nothing
% else can meet it half-built.
world(moore).
cell(empty). cell(go).
cell(parked(D)) :- direction(D).
cell(b(K, I)) :- member(K, [1, 2, 3]), direction(I).
cell(m(I, O)) :- direction(I), direction(O), I \== O.

bond_dir(b, m(I, _), I, in).
bond_dir(b, m(_, O), O, out).
bond_dir(b, parked(O), O, out).
bond_dir(b, b(_, I), I, in).

% the builder's steps (directions of the Moore world, clockwise from east:
% 1 south-east, 3 south-west, 5 north-west, 7 north-east)
step(1, 5). step(2, 7). step(3, 1). step(4, 3).

r(go, empty, parked(D), b(1, E), 1.0, D) :- step(1, D), is_opposite(E, D).
r(b(K, I), empty, m(I, D), b(K1, E), 1.0, D) :- K1 is K + 1, K1 =< 3, step(K1, D), is_opposite(E, D).
r(b(3, I), parked(O), m(I, D), m(E, O), 1.0, D) :- step(4, D), is_opposite(E, D).

color(empty, '#0b1018'). color(go, '#ffd36b'). color(parked(_), '#ffd36b').
color(b(_, _), '#e5534b'). color(m(_, _), '#7fd0ff').
