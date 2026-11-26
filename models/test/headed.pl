% NPC bugs that crawl along their heading, written in plain Prolog: a reaction
% that calls the crawling command, with direction weights facing the heading
% (rate 4 a unit, all on one bond, so 1 per bond). The player is a bug of its
% own kind, h(me, D), with no such reaction; one key moves it the way it faces,
% since crawling exists only in that direction (tests/test_game.mjs).
cell(empty). cell(h(W, D)) :- member(W, [npc, me]), direction(D).
command(crawl, D, h(W, D), empty, empty, h(W, D)) :- member(W, [npc, me]), direction(D), move(player).
dir(h(npc, D), D, 1). dir(h(npc, _), _, 0).
r(A, B, C, D, 1.0) :- A = h(npc, _), command(crawl, _, A, B, C, D).
key(t, pressed, keypress(player, crawl, D)) :- direction(D).        % crawling exists only along the heading
color(empty, '#000000'). color(h(_, _), '#ffffff').
world_size(32, 32).
begin :- write(5, 5, h(me, 1)), write(20, 8, h(npc, 0)), place(player, 5, 5).

include('../lib/game.pl').   % keypress/3
