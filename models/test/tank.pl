% A tank with relative controls (tests/test_game.mjs, the viewer's keypad):
% left and right turn it a quarter, r turns it about, up drives it forward
% along its heading and down backs it up. Where it faces is its icon's
% face(D); the compiler finds each key's part from that, and the viewer
% lays them out as a keypad.
cell(empty). cell(t(D)) :- direction(D).
% a site reaction turns the tank on its own cell (directions 0 right,
% 1 down, 2 left, 3 up, so a left turn is three quarters clockwise)
r(t(D), t(E), R) :- E is (D + 3) mod 4, key(left, G), R = 6 * G.
r(t(D), t(E), R) :- E is (D + 1) mod 4, key(right, G), R = 6 * G.
r(t(D), t(E), R) :- E is (D + 2) mod 4, key(r, G), R = 6 * G.
% forward on the bond toward the heading, backward on the bond behind
r(t(D), empty, empty, t(D), R, D) :- swap, key(up, G), R = 8 * G.
r(t(D), empty, empty, t(D), R, B) :- direction(B), B =:= (D + 2) mod 4, swap, key(down, G), R = 4 * G.
color(empty, '#101418'). color(t(_), '#7fe0ff').
icon(t(D), 'lorc/arrowhead', [color('#7fe0ff'), face(D), turn(-135)]).
character(tank, t(3)). spawn(tank, 5, 5).
world_size(12, 12).
