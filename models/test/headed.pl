% NPCs whose action has one direction per state: bugs crawl along their
% heading (npc_rate expands to r/5 with generated dir/3 weights). A cursor
% bound to one bug moves it with a key in its own direction (tests/test_game.mjs).
cell(empty). cell(h(D)) :- direction(D).
action(crawl, D, h(D), empty, empty, h(D), follow) :- direction(D).
npc_rate(crawl, h(_), 4.0).
heading(h(D), D) :- direction(D).
key(t, crawl, own, pressed).
cursor(player, at(5, 5)).
color(empty, '#000000'). color(h(_), '#ffffff').
level_size(32, 32).
level_cell(5, 5, h(1)).
level_cell(20, 8, h(0)).
level_cell(_, _, empty).
