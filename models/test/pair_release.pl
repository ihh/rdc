% release/1 in a pair reaction (tests/test_bonds.mjs): zappers z wander
% among a moving chain and remove the monomer next to them, releasing its
% bonds (release(neighbor)): its partners' ports become null in the same
% event, so the chain breaks cleanly into pieces.
cell(empty). cell(z).
cell(m(I, O)) :- port(I), port(O).
port(null).
port(D) :- direction(D).
bond_dir(b, m(I, _), I, in).
bond_dir(b, m(_, O), O, out).
bond_type(b, chain).
m(_, _) + empty => empty + m(_, _) @ 1.0 :- carry(home:b, neighbor:b).
z + empty => empty + z @ 2.0.
z + m(_, _) => z + empty @ 0.2 :- release(neighbor).
