% The chain of chain.pl in the reaction syntax, with the American keyword
% neighbor and no dir (the carry's direction is implicit)
% (tests/test_compiler.pl): the same tables as chain.pl.
cell(empty).
cell(m(I, O)) :- port(I), port(O).
port(null).
port(D) :- direction(D).

bond_dir(b, m(I, _), I, in).
bond_dir(b, m(_, O), O, out).
bond_type(b, chain).

m(I, O) + empty => empty + m(_, _) @ 1.0 :- carry(home:b, neighbor:b), I = I, O = O.
