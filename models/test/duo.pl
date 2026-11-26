% Two channels (tests/test_game.mjs): two cursors, each played by its own
% keyboard, with the same keys and command; playing/1 tells a key's goal
% which cursor its channel plays. Also the agent declarations (drive/3,
% reward/2) and the curriculum stage (stage/1: stage 2 adds a coin).
include('../lib/game.pl').   % keypress/3
cell(empty). cell(coin). cell(p(N)) :- member(N, [1, 2]).
r(empty, coin, empty, coin, 0.0).            % (a model needs a reaction; this one never fires)
cursor_of(1, p1). cursor_of(2, p2).
score_of(1, score1). score_of(2, score2).
command(go(D), D, p(N), empty, empty, p(N)) :- direction(D), cursor_of(N, C), move(C).
command(go(D), D, p(N), coin, empty, p(N)) :- direction(D), cursor_of(N, C), move(C), score_of(N, M), gain(M, 1).
key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
key(K, pressed, ( playing(C), keypress(C, go(D), D) )) :- key_dir(K, D).
meter(score1, stock(0, 0, 99)). meter(score2, stock(0, 0, 99)).
world_size(12, 12).
begin :- write(2, 2, p(1)), write(8, 8, p(2)), place(p1, 2, 2), place(p2, 8, 8).
begin :- stage(S), S >= 2, write(3, 2, coin).
drive(seeker, p(_), []).
reward(p1, score1). reward(p2, score2).
