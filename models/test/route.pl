% route/6 and tap to go (tests/test_game.mjs): a walker on an open board
% with a wall in the middle; the goto tool walks it to a tapped cell.
cell(floor). cell(wall). cell(me).
key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
r(me, floor, floor, me, R, Dir) :- key_dir(K, Dir), swap, key(K, G), R = 10 * G.
walkable([floor]).
tool_for(me, goto).                          % (the walker may tap to go; no other state may)
character(walker, me). spawn(walker, 2, 2).
world_size(20, 20).
begin :- forall(between(4, 15, Y), write(10, Y, wall)).
include('../lib/goto.pl').
