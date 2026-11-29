% A clocked chain whose monomers decay politely (tests/test_clock.mjs): the
% chain of decay_release.pl with a declared clock on each monomer, so its
% moves and its site reaction with release/1 run on the clocked kernel; the
% partners' ports are set to null in the same event.
cell(empty).
cell(m(I, O)) :- port(I), port(O).
port(null).
port(D) :- direction(D).
bond_dir(b, m(I, _), I, in).
bond_dir(b, m(_, O), O, out).
bond_type(b, chain).
clock(m(_, _), 4, 0.25).
m(_, _) + empty => empty + m(_, _) @ 1.0 :- carry(home:b, neighbor:b).
m(_, _) => empty @ 0.3 :- release(home:b).
