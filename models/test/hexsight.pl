% Sight and icon rotation on a hex world (tests/test_game.mjs).
world(hex).
cell(empty). cell(wall). cell(me(D)) :- direction(D).
r(wall, wall, wall, wall, 0.0).
cursor(player, first(me(_))).
sight(player, 4).
transparent(empty). transparent(me(_)).
rotate(me(D), D) :- direction(D).
icon(me(_), 'lorc/arrowhead').
level_size(16, 16).
level_cell(8, 8, me(0)).
level_cell(10, 8, wall).                % two east of the player
level_cell(_, _, empty).
color(empty, '#16202b'). color(wall, '#7a7f87'). color(me(_), '#16202b').
