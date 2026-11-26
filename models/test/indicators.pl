% Key and idle indicators in rates (tests/test_indicators.mjs): a player cell
% steps toward a held (or tapped) arrow at 10 a unit, and wanders at 0.5 on
% each bond when no cursor is on it; its cursor follows it (move/1).
cell(empty). cell(me).
key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
r(me, empty, empty, me, R, Dir) :- direction(Dir), move(player),
    ( key_dir(K, Dir), key(K, G), R = 10 * G ; idle(G), R = 0.5 * G ).
