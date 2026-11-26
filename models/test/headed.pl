% Bugs that crawl along their heading (tests/test_game.mjs): NPC bugs at 4 a
% unit on the bond toward the heading; the player is a bug of its own kind,
% h(me, D), that crawls the way it faces while t is held (r/6 puts the rate
% on that bond only).
cell(empty). cell(h(W, D)) :- member(W, [npc, me]), direction(D).
r(h(npc, D), empty, empty, h(npc, D), 4.0, D).
r(h(me, D), empty, empty, h(me, D), R, D) :- swap, key(t, G), R = 20 * G.
color(empty, '#000000'). color(h(_, _), '#ffffff').
character(bug, h(me, 1)). spawn(bug, 5, 5).
world_size(32, 32).
begin :- write(20, 8, h(npc, 0)).
