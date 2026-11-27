% Polymers that assemble from monomers (tests/test_polymers.mjs): free
% monomers m(In, Out) drift on the Moore world, carrying whatever bonds
% they have; two neighbours whose facing ports are free bond at a low rate
% (an out port of one and the in port of the other, written in the
% reaction's two cells), and a bond breaks at a lower rate. A monomer never
% points its in and out the same way, so no two monomers bond both ways.
world(moore).
cell(empty).
cell(m(I, O)) :- port(I), port(O), apart(I, O).
port(null).
port(D) :- direction(D).
apart(X, Y) :- ( X == null -> true ; Y == null -> true ; X \== Y ).

bond_dir(b, m(I, _), I, in).
bond_dir(b, m(_, O), O, out).

r(m(_, _), empty, empty, m(_, _), 1.0, _) :- carry(home:b, neighbour:b).
% a bond forms between facing free ports, and breaks
r(m(I1, null), m(null, O2), m(I1, D), m(E, O2), 0.05, D) :- is_opposite(E, D), apart(I1, D), apart(E, O2).
r(m(I1, D), m(E, O2), m(I1, null), m(null, O2), 0.01, D) :- is_opposite(E, D).

color(empty, '#0b1018'). color(m(_, _), '#7fd0ff').
