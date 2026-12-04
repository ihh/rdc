% Light that follows the game time (tests/test_daylight.mjs). A day of 20 s
% has a sinusoid peaking at noon (time 0), and daylight is that sinusoid
% clipped: full by day, none by night, and a smooth ramp at dawn and dusk.
% A window gives daylight four cells around, grass gives it a cell around
% (its brightness written with basis/2), a torch burns by night (a sinusoid
% peaking at midnight) and flickers, and the ambient level goes from 0.1 by
% night to 0.3 by day. Walls block light and windows pass half of it.
cell(floor). cell(wall). cell(window). cell(grass). cell(torch). cell(me).
me + floor => floor + me @ R :- dir(D), key_dir(K, D), key(K, G), R = 10 * G, swap.
key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
character(walker, me). spawn(walker, 1, 1).
view(me, 6).
day_length(20).
time_basis(sun, T, sinusoidal(T, D, 0)) :- day_length(D).
time_basis(daylight, T, min(1, max(0, 3 * sinusoidal(T, D, 0) - 1))) :- day_length(D).
light(window, 4, '#ffffff', daylight).
light(grass, 1, '#ffffff', B) :- basis(daylight, B).
light(torch, 2, '#ff0000', [flicker(0.3, 0.2), sinusoidal(20, 0.5)]).
ambient_light(A) :- basis(daylight, D), A = 0.1 + 0.2 * D.
transmits(wall, 0).
transmits(window, 0.5).
color(floor, '#808080'). color(wall, '#444444'). color(window, '#8ab4d8'). color(grass, '#2a5a2a').
color(torch, '#ffcc66'). color(me, '#55ccff').
world_size(16, 12).
begin :- write(8, 0, window), write(2, 10, grass), write(12, 8, torch), write(8, 3, wall).
