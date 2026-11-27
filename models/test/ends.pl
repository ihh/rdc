% A polymer that grows and shrinks at its ends (tests/test_polymers.mjs):
% an end monomer (a free port) lays a new monomer into an empty neighbour,
% bonded to it, and the last monomer at either end is removed by a
% reaction along its own bond, so its partner is the reaction's other cell.
% Monomers also drift, carrying their bonds. Growth has a chance in each
% empty direction and shrinkage only along the bond, so growth is slower
% per direction, and the chain stays near a length. On the Moore world.
world(moore).
cell(empty).
cell(m(I, O)) :- port(I), port(O), apart(I, O).
port(null).
port(D) :- direction(D).
apart(X, Y) :- ( X == null -> true ; Y == null -> true ; X \== Y ).

bond_dir(b, m(I, _), I, in).
bond_dir(b, m(_, O), O, out).

r(m(_, _), empty, empty, m(_, _), 1.0, _) :- carry(home:b, neighbour:b).
% growth at the 3' end and at the 5' end
r(m(I, null), empty, m(I, D), m(E, null), 0.05, D) :- is_opposite(E, D), apart(I, D).
r(m(null, O), empty, m(D, O), m(null, E), 0.05, D) :- is_opposite(E, D), apart(D, O).
% shrinkage: the last monomer goes, its partner's port is freed
r(m(I, D), m(E, null), m(I, null), empty, 0.3, D) :- is_opposite(E, D).
r(m(D, O), m(null, E), m(null, O), empty, 0.3, D) :- is_opposite(E, D).

color(empty, '#0b1018'). color(m(_, _), '#7fd0ff').
