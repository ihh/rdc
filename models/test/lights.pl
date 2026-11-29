% light/3, light/4 and ambient_light/1 (tests/test_game.mjs): a white torch
% of radius 2 that flickers (by up to 30% on a time scale of 0.2 s) and a
% steady red lamp of radius 1 light the tiles around them, falling off with
% distance; a wall blocks light (transparent/1, as for sight);
% unlit tiles are drawn at the ambient level.
cell(floor). cell(wall). cell(torch). cell(lamp). cell(me).
me + floor => floor + me @ R :- dir(D), key_dir(K, D), key(K, G), R = 10 * G, swap.
key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
character(walker, me). spawn(walker, 1, 1).
view(me, 4).
transparent(floor). transparent(torch). transparent(lamp). transparent(me).
light(torch, 2, '#ffffff', flicker(0.3, 0.2)).
light(lamp, 1, '#ff0000').
ambient_light(0.2).
color(floor, '#808080'). color(wall, '#444444'). color(torch, '#ffcc66'). color(lamp, '#cc3333'). color(me, '#55ccff').
world_size(12, 8).
begin :- write(4, 4, torch), write(9, 4, lamp), write(6, 4, wall).
