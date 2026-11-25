% NPC bugs that crawl along their heading, written in plain Prolog: a reaction
% that calls the crawling action, with direction weights facing the heading
% (rate 4 a unit, all on one bond, so 1 per bond). The player is a bug of its
% own kind, h(me, D), with no such reaction; a key moves it in its own
% direction (tests/test_game.mjs).
cell(empty). cell(h(W, D)) :- member(W, [npc, me]), direction(D).
action(crawl, D, h(W, D), empty, empty, h(W, D), follow) :- member(W, [npc, me]), direction(D).
dir(h(npc, D), D, 1). dir(h(npc, _), _, 0).
r(A, B, C, D, 1.0) :- A = h(npc, _), action(crawl, _, A, B, C, D, _).
heading(h(W, D), D) :- member(W, [npc, me]), direction(D).
key(t, crawl, own, pressed).
cursor(player, at(5, 5)).
color(empty, '#000000'). color(h(_, _), '#ffffff').
level_size(32, 32).
level_cell(5, 5, h(me, 1)).
level_cell(20, 8, h(npc, 0)).
level_cell(_, _, empty).
