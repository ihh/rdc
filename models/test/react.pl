% A reaction whose rest runs when it fires (tests/test_game.mjs): the goals
% from measure/2 on read and change the game, so they run in Prolog on the
% board as it is when the outcome fires; while they fail, nothing happens.
cell(empty). cell(seed). cell(flower).
% a seed vanishes at 1.0 a bond; when it does, it scores, while the score is
% below 5, and a flower appears at the origin (the rest runs when it fires)
r(seed, X, empty, X, 1.0) :- cell(X), measure(score, V), V < 5, gain(score, 1), write(0, 0, flower).
meter(score, stock(0, 0, 10)).
world_size(8, 8).
begin :- forall(between(1, 10, K), ( X is K mod 8, Y is K // 8 + 2, write(X, Y, seed) )).
