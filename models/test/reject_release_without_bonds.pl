% Rejected (tests/test_compiler.pl): release_without_bonds (release/1 in a
% model that declares no bonds)
cell(a). cell(b).
a + b => b + a @ 1 :- release(home:x).
