% A clause that can never happen (tests/test_bonds.mjs): on the von Neumann
% world a monomer cannot step without leaving a bonded partner two cells
% away, and cell/1 here allows no monomer without a bond, so the move's
% outputs are never legal; the compiler finds this (lib/rd_bond.pl
% live_report) and rejects the clause.
cell(empty).
cell(m(I, O)) :- port(I), port(O), apart(I, O), \+ ( I == null, O == null ).
port(null).
port(D) :- direction(D).
apart(X, Y) :- ( X == null -> true ; Y == null -> true ; X \== Y ).
bond_dir(b, m(I, _), I, in).
bond_dir(b, m(_, O), O, out).
r(m(_, _), empty, empty, m(_, _), 1.0, _) :- carry(home:b, neighbour:b).
