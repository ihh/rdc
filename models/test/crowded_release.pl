% Monomers that die when crowded, letting go of their bonds
% (tests/test_bonds.mjs): the moving chain of chain.pl, and a site reaction
% that counts the neighboring monomers (tally/2) and removes a monomer with
% four or more, releasing its bonds (release/1), so its partners' ports
% are null in the same event.
cell(empty).
cell(m(I, O)) :- port(I), port(O).
port(null).
port(D) :- direction(D).
bond_dir(b, m(I, _), I, in).
bond_dir(b, m(_, O), O, out).
bond_type(b, chain).
m(_, _) + empty => empty + m(_, _) @ 1.0 :- carry(home:b, neighbor:b).
m(_, _) => empty @ 0.5 :- tally(m(_, _), N), N >= 4, release(home:b).
