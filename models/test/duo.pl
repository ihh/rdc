% Two terminals (tests/test_game.mjs): two characters, each played by its own
% keyboard with the same keys; a coin pays the terminal whose player picked
% it up (gain/2 goes to the terminal at A). Also the agent declarations
% (drive/3, reward/2) and the curriculum stage (stage/1: stage 2 adds a coin).
cell(empty). cell(coin). cell(p(N)) :- member(N, [1, 2]).
key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
step(p(N), empty, empty, p(N)) :- swap.
step(p(N), coin, empty, p(N)) :- swap, gain(score, 1).
r(A, B, C, D, R, Dir) :- key_dir(K, Dir), cell(A), A = p(_), step(A, B, C, D), key(K, G), R = 20 * G.
meter(score, stock(0, 0, 99)).
character(one, p(1)). spawn(one, 2, 2).
character(two, p(2)). spawn(two, 8, 8).
world_size(12, 12).
begin :- stage(S), S >= 2, write(3, 2, coin).
drive(seeker, p(_), []).
reward(seeker, score).
