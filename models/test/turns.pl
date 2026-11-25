% Turn pacing and icon rotation (tests/test_game.mjs): the world waits for the
% player at each update of the player's cell, whose clock (nearly regular,
% mean 0.5) sets a turn's length. Bugs crawl along their heading meanwhile; a
% second cursor bound to one changes nothing about it.
cell(empty). cell(me). cell(h(D)) :- direction(D).
action(crawl, D, h(D), empty, empty, h(D), follow) :- direction(D).
action(go(D), D, me, empty, empty, me, follow) :- direction(D).
dir(h(D), D, 1). dir(h(_), _, 0).
r(A, B, C, D, 1.0) :- A = h(_), action(crawl, _, A, B, C, D, _).
turns(player).
clock(me, 50, 0.5).
key(right, go(0), 0, pressed).
key(left, go(2), 2, pressed).
cursor(player, first(me)).
cursor(bug, at(10, 10)).
rotate(h(D), D) :- direction(D).
icon(h(_), 'lorc/ghost').
level_size(24, 24).
level_cell(2, 2, me).
level_cell(10, 10, h(0)).
level_cell(5, 18, h(3)).
level_cell(_, _, empty).
