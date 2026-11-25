% Turn pacing, random presses under a cursor, and icon rotation
% (tests/test_game.mjs): the world waits for the player at each update of the
% player's cell, whose clock (nearly regular, mean 0.5) sets a turn's length.
cell(empty). cell(me). cell(h(D)) :- direction(D).
action(crawl, D, h(D), empty, empty, h(D), follow) :- direction(D).
action(go(D), D, me, empty, empty, me, follow) :- direction(D).
npc_rate(crawl, h(_), 4.0).
npc_under_cursor(crawl).                 % a bound bug keeps crawling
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
