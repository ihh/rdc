% Turn pacing and icon rotation (tests/test_game.mjs): the world waits for the
% player at each update of the player's cell, whose clock (nearly regular,
% mean 0.5) sets a turn's length. Bugs crawl along their heading meanwhile; a
% second cursor bound to one changes nothing about it.
cell(empty). cell(me). cell(h(D)) :- direction(D).
action(crawl, D, h(D), empty, empty, h(D)) :- direction(D).
action(go(D), D, me, empty, empty, me) :- direction(D), move(player).
dir(h(D), D, 1). dir(h(_), _, 0).
r(A, B, C, D, 1.0) :- A = h(_), action(crawl, _, A, B, C, D).
turns(player).
clock(me, 50, 0.5).
key(right, pressed, act(player, go(0), 0)).
key(left, pressed, act(player, go(2), 2)).

rotate(h(D), D) :- direction(D).
icon(h(_), 'lorc/ghost').
world_size(24, 24).
begin :- write(2, 2, me), write(10, 10, h(0)), write(5, 18, h(3)), place(player, 2, 2), place(bug, 10, 10).

include('../lib/game.pl').   % act/3
