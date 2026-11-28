% Rejected (tests/test_compiler.pl): pair_tally
cell(a). cell(b).
a + b => b + a @ 1 :- tally(a, N), N > 1.
