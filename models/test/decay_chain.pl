% A chain whose monomers decay on their own (tests/test_bonds.mjs): the
% moving chain of chain.pl, with a site reaction that removes a monomer. A
% site reaction cannot reach the monomer's partners, so each is left with
% a port pointing at an empty cell, and resets it to null the next time it
% moves (carry finds no port pointing back).
include('chain.pl').
r(m(_, _), empty, 0.02).
