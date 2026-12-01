% The wide state of models/test/wide_state.pl with declared clocks
% (tests/test_wide.mjs): food waits a gamma delay of shape 3 before it can
% be eaten, and a walker's delay has a shape that grows with its rank. The
% clock classes read the rank, a field the layout would otherwise put in
% word 1, so it moves to word 0 (rdc.pl word0_fields), where the clocked
% kernel's class lookup reads it.
include('wide_state.pl').
clock(food(_), 3).
clock(w(_, _, _, _, _, _, _, _, _, _, R), S) :- S is 1 + R // 4.
