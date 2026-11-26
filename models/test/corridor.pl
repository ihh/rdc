% A corridor (tests/test_learn.mjs): walk to the coin. The smallest game an
% agent can learn that needs it to look: two keys, a few states, one reward,
% the coin at either end and the player somewhere between. A random presser
% takes a long time; the best player walks straight there. The view (radius
% 4) shows the coin from anywhere in the corridor.
include('../lib/game.pl').   % keypress/3
cell(floor). cell(wall). cell(coin). cell(me).
r(floor, coin, floor, coin, 0.0).            % (a model needs a reaction; this one never fires)
command(go(D), D, me, floor, floor, me) :- direction(D), move(player).
command(go(D), D, me, coin, floor, me) :- direction(D), move(player), gain(coins, 1).
key_dir(right, 0). key_dir(left, 2).
key(K, all([held, cooldown(100)]), keypress(player, go(D), D)) :- key_dir(K, D).
meter(coins, stock(0, 0, 1)).
show(coins, number(1), 'COINS', top_left).
view(player, 4).
world_size(7, 7).                            % (boards are square: the corridor is row 0, walls elsewhere)
color(floor, '#202830'). color(wall, '#707070'). color(coin, '#f0c020'). color(me, '#40c0f0').
begin :- forall(( between(0, 6, X), between(0, 6, Y), ( Y > 0 ; X =:= 0 ; X =:= 6 ) ), write(X, Y, wall)),
    random_member(C, [1, 5]), write(C, 0, coin),
    random_between(2, 4, X), write(X, 0, me), place(player, X, 0).
happen(inf, won, 60) :- measure(coins, 1), finish('The coin').
drive(walker, me, []).
reward(player, coins).

policy_value(walker, [ cells(patch(1)), embed(4), conv(8, 3, 2), flatten, join(side), dense(32), heads([keys, value]) ]).
learn(walker, ppo([ envs(8), horizon(32), epochs(4), minibatch(64), rate(3.0e-3), entropy_weight(0.01),
                    discount(0.97), episode_limit(60), steps(30_000), seed(1) ])).
