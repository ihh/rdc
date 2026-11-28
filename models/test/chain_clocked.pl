% A chain on declared clocks (tests/test_bonds.mjs): the moving chain of
% chain.pl, each monomer waiting a near-regular delay (shape 20, mean 0.5)
% after it moves before it may move again. The armed phase is the Markov
% chain's thinning, so a move whose bond fix-up is refused is a null event
% and the chain stays one doubly linked list.
include('chain.pl').
clock(m(_, _), 20, 0.5).
