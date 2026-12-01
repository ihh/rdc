% models/test/wide_game.pl with a player wider than 64 bits
% (tests/test_game.mjs): p(Facing, Coins, Steps, Tag, Badge, Seal) carries
% three fields of 16 bits that only move with it, 66 bits in two words.
% The game layer reads cells of two words: the per-state tables keyed by
% the fields they read, the script interpreter decoding cells, the
% character's spawn state.
cell(empty). cell(wall). cell(coin).
cell(p(D, C, S, T, B, X)) :- member(D, [0, 1, 2, 3]), between(0, 255, C), between(0, 63, S),
    between(0, 65535, T), between(0, 65535, B), between(0, 65535, X).

key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
next(N, M) :- M is min(255, N + 1).
step(N, M) :- M is min(63, N + 1).
p(_, C, S, T, B, X) + empty => empty + p(D, C, S1, T, B, X) @ R :- dir(D), key_dir(K, D), key(K, G), R = 10 * G, step(S, S1), swap.
p(_, C, S, T, B, X) + coin => empty + p(D, C1, S1, T, B, X) @ R :- dir(D), key_dir(K, D), key(K, G), R = 10 * G, next(C, C1), step(S, S1), swap.

character(player, p(0, 0, 0, 40000, 12345, 65535)).
spawn(player, 2, 2).
view(p(_, _, _, _, _, _), 3).
sight(p(_, C, _, _, _, _), R) :- R is 2 + C // 2.
happen(inf, world(rich), 20) :- count_type(p(_, 3, _, _, _, _), N), N > 0, finish('Three coins').

color(empty, '#000000'). color(wall, '#777777'). color(coin, '#ffcc33'). color(p(_, _, _, _, _, _), '#55ccff').
world_size(12, 5).
begin :- write(4, 2, coin), write(6, 2, coin), write(8, 2, coin).
