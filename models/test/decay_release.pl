% Monomers that decay politely (tests/test_bonds.mjs): the moving chain of
% chain.pl, with a site reaction that removes a monomer and releases its
% bonds, so its partners' ports are null at once (decay_chain.pl leaves them
% dangling until the partners move).
cell(empty).
cell(m(I, O)) :- port(I), port(O).
port(null).
port(D) :- direction(D).
bond_dir(b, m(I, _), I, in).
bond_dir(b, m(_, O), O, out).
bond_type(b, chain).
m(_, _) + empty => empty + m(_, _) @ 1.0 :- carry(home:b, neighbor:b).
m(_, _) => empty @ 0.02 :- release(home:b).
