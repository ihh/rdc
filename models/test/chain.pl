% Polymers as doubly linked lists (tests/test_bonds.mjs): a monomer m(In,
% Out) holds two ports of the bond pair b, In pointing at the monomer
% before it and Out at the one after (null at the chain's ends). A monomer
% moves into an empty neighbour carrying both its bonds: its partners'
% ports are redirected to its new cell, and a move that would take it out
% of reach of a partner cannot happen, so chains stay connected.
cell(empty).
cell(m(I, O)) :- port(I), port(O).
port(null).
port(D) :- direction(D).

bond_dir(b, m(I, _), I, in).
bond_dir(b, m(_, O), O, out).
bond_type(b, chain).

r(m(I, O), empty, empty, m(_, _), 1.0, _) :- carry(home:b, neighbour:b), I = I, O = O.

color(empty, '#0b1018').
color(m(_, _), '#7fd0ff').
bond_style(b, [color('#f4d35e'), width(0.3), radius(0.3)]).
