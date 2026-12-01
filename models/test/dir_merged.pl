% Per-direction bounds after merging (tests/test_clock.mjs): with the
% dispatch on A's tag alone (--dispatch=a; 17 top-level kinds chose it when
% dispatch on both tags stopped at 4-bit tags), the drain's two
% orthogonal rules merge into a unit keyed on only the lowest direction bit
% (orthogonal or diagonal). The clocked kernel's bound for each direction
% must read that bit as part of the direction, not as the whole direction:
% the drain then wets each orthogonal neighbor half of the time, as the
% uniformized kernel has it.
world(moore).
orth(0). orth(2). orth(4). orth(6).
cell(floor). cell(puddle). cell(fixed(drain)).
cell(k1). cell(k2). cell(k3). cell(k4). cell(k5). cell(k6). cell(k7).
cell(k8). cell(k9). cell(k10). cell(k11). cell(k12). cell(k13). cell(k14).
fixed(drain) + floor => fixed(drain) + puddle @ 0.1 :- dir(D), orth(D).
fixed(drain) + puddle => fixed(drain) + floor @ 0.1 :- dir(D), orth(D).
k1 + floor => floor + k1 @ 1.0 :- dir(D), orth(D).
