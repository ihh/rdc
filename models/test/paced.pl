% Turns with exponential waits (tests/test_game.mjs): a clock of shape 1 is an
% exponential wait, here with mean 1/4: the rate at which an NPC stepping at
% 1.0 a bond over four directions would move. The clock is plain Prolog.
cell(empty). cell(me).
command(step, D, me, empty, empty, me) :- direction(D), move(player).
clock(me, 1, M) :- npc_step_rate(R), num_dirs(K), M is 1 / (R * K).
npc_step_rate(1.0).
r(me, X, me, X, 0.0) :- cell(X).           % (a model needs a reaction; this one never fires)
turns(player).
key(right, pressed, keypress(player, step, 0)).
key(left, pressed, keypress(player, step, 2)).
world_size(64, 8).
begin :- write(30, 3, me), place(player, 30, 3).

include('../lib/game.pl').   % keypress/3
