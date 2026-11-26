% Sight and icon facing on a hex world (tests/test_game.mjs).
world(hex).
cell(empty). cell(wall). cell(me(D)) :- direction(D).
r(wall, wall, wall, wall, 0.0).
r(me(D), X, me(E), X, R) :- cell(X), direction(E), E =\= D, key(t, G), R = G.   % t turns it
sight(me(_), 4).
transparent(empty). transparent(me(_)).
icon(me(D), 'lorc/arrowhead', [face(D)]).
character(looker, me(0)). spawn(looker, 8, 8).
world_size(16, 16).
begin :- write(10, 8, wall).   % a wall two east of the player
color(empty, '#16202b'). color(wall, '#7a7f87'). color(me(_), '#16202b').
