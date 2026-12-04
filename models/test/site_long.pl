% Site reactions with constant rates on a state of more than 32 bits
% (tests/test_site_long.mjs): each site outcome is a long entry, the new
% state's word stored after its rate and program bits. A marked cell
% (first field above 0) decays to v(0, 0, 0) at rate 1 and is never made
% again, so after time t a share exp(-t) of the marked cells is left. (A
% thinning step meant for time-dependent site rates once read the new
% state as an expression index here, and no site outcome fired.)
cell(plain).
cell(v(A, B, C)) :- between(0, 2047, A), between(0, 2047, B), between(0, 2047, C).
v(A, _, _) => v(0, 0, 0) @ 1 :- A > 0.
init(v(1, 2, 3), 1).
