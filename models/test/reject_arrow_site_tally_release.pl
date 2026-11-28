% Rejected (tests/test_compiler.pl): site_tally_release
cell(a). cell(b).
a => b @ 1 :- tally(a, N), N > 1, release(home:x).
