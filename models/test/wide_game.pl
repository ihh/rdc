% A game with more states than a state-by-state table would hold
% (tests/test_game.mjs): the player p(Facing, Coins, Steps) counts coins up
% to 255 and steps up to 63, 65,539 states in all. The game layer keys its
% per-state tables (view/2, sight/2) by the fields they read, and the
% script interpreter decodes cells as it meets them.
cell(empty). cell(wall). cell(coin).
cell(p(D, C, S)) :- member(D, [0, 1, 2, 3]), between(0, 255, C), between(0, 63, S).

key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
next(N, M) :- M is min(255, N + 1).
step(N, M) :- M is min(63, N + 1).
p(_, C, S) + empty => empty + p(D, C, S1) @ R :- dir(D), key_dir(K, D), key(K, G), R = 10 * G, step(S, S1), swap.
p(_, C, S) + coin => empty + p(D, C1, S1) @ R :- dir(D), key_dir(K, D), key(K, G), R = 10 * G, next(C, C1), step(S, S1), swap.

character(player, p(0, 0, 0)).
spawn(player, 2, 2).
view(p(_, _, _), 3).
sight(p(_, C, _), R) :- R is 2 + C // 2.
happen(inf, world(rich), 20) :- count_type(p(_, 3, _), N), N > 0, finish('Three coins').

color(empty, '#000000'). color(wall, '#777777'). color(coin, '#ffcc33'). color(p(_, _, _), '#55ccff').
world_size(12, 5).
begin :- write(4, 2, coin), write(6, 2, coin), write(8, 2, coin).
