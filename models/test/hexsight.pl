% Sight and icon rotation on a hex world (tests/test_game.mjs).
world(hex).
cell(empty). cell(wall). cell(me(D)) :- direction(D).
r(wall, wall, wall, wall, 0.0).
sight(player, 4).
transparent(empty). transparent(me(_)).
rotate(me(D), D) :- direction(D).
icon(me(_), 'lorc/arrowhead').
world_size(16, 16).
begin :- write(8, 8, me(0)), write(10, 8, wall), place(player, 8, 8).   % a wall two east of the player
color(empty, '#16202b'). color(wall, '#7a7f87'). color(me(_), '#16202b').
