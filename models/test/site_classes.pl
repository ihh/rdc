% Site bounds per clock class (tests/test_site_bounds.mjs). Under the
% clocked kernel a cell attempts its site reactions at its class's site
% bound for its key value: rock and the walker have no site reaction and
% attempt none, floor at most 2 a unit (moss on all four neighbors), moss
% 1 or 0.5, a dark lamp 8 where its key is latest and 0 elsewhere, a lit
% one 2. The module's largest, 8, is what every cell attempted before.
cell(rock). cell(floor). cell(me).
cell(moss(A)) :- between(0, 3, A).
cell(lamp(off)). cell(lamp(on)).
clock(me, 20, 0.05).
key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
% moss spreads onto floor next to it, ages, and dies back to floor
floor => moss(0) @ R :- tally(moss(_), N), R is 0.5 * N.
moss(A) => moss(A1) @ 1.0 :- A < 3, A1 is A + 1.
moss(3) => floor @ 0.5.
% a lamp lights while its cell's key l is latest, and goes out at 2
lamp(off) => lamp(on) @ R :- key(l, G), R = 8 * G.
lamp(on) => lamp(off) @ 2.0.
% the walker steps onto floor toward a held arrow, and trampling moss
% clears it
r(me, floor, floor, me, R, D) :- direction(D), key_dir(K, D), swap, key(K, G), R = 50 * G.
r(me, moss(_), floor, me, R, D) :- direction(D), key_dir(K, D), swap, key(K, G), R = 50 * G.
color(rock, '#555555'). color(floor, '#ddccaa'). color(me, '#3366cc').
color(moss(_), '#44aa44'). color(lamp(off), '#222222'). color(lamp(on), '#ffee66').
