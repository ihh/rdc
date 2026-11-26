% NPC bugs that crawl along their heading, written in plain Prolog: a reaction
% that calls the crawling command, at 4 a unit on the bond toward the heading. The player is a bug of its
% own kind, h(me, D), with no such reaction; one key moves it the way it faces,
% since crawling exists only in that direction (tests/test_game.mjs).
cell(empty). cell(h(W, D)) :- member(W, [npc, me]), direction(D).
command(crawl, D, h(W, D), empty, empty, h(W, D)) :- member(W, [npc, me]), direction(D), move(player).
r(A, B, C, D, 4.0, H) :- A = h(npc, H), command(crawl, _, A, B, C, D).   % 4 a unit, toward the heading
key(t, pressed, keypress(player, crawl, D)) :- direction(D).        % crawling exists only along the heading
color(empty, '#000000'). color(h(_, _), '#ffffff').
world_size(32, 32).
begin :- write(5, 5, h(me, 1)), write(20, 8, h(npc, 0)), place(player, 5, 5).

include('../lib/game.pl').   % keypress/3
