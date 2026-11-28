% Visit counter: every attempt increments its source site (and the neighbour
% it points at keeps a direction histogram). Used to test bond selection.
cell(c(K, D)) :- between(0, 1023, K), between(0, 15, D).
c(K, D) + c(K2, D2) => c(K1, D) + c(K2, D3) @ 1.0 :- K < 1023, K1 is K + 1, D2 < 15, D3 is D2 + 1.
