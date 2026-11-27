% A flexible wall (tests/test_bonds.mjs): a closed ring of wall monomers
% w(In, Out) whose ports hold only orthogonal directions, on the Moore
% world. A wall monomer steps into an empty neighbour in any of the eight
% directions, carrying its bonds; a step that would leave a bond diagonal
% cannot happen, so the ring stays 4-connected while it flexes (a corner
% monomer jumps across its corner). A particle inside steps only
% orthogonally, so it can never pass between two bonded wall cells, and the
% ring holds it.
world(moore).
cell(empty). cell(p).
cell(w(I, O)) :- port(I), port(O).
port(null).
port(D) :- is_orthogonal(D).

bond_dir(b, w(I, _), I, in).
bond_dir(b, w(_, O), O, out).
bond_type(b, wall).

r(w(_, _), empty, empty, w(_, _), 1.0, _) :- carry(home:b, neighbour:b).
r(p, empty, empty, p, 4.0, D) :- is_orthogonal(D).

color(empty, '#0b1018'). color(p, '#ffd36b'). color(w(_, _), '#7fd0ff').
