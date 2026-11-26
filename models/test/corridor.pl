% A corridor (tests/test_learn.mjs): walk to the coin. The smallest game an
% agent can learn that needs it to look: two keys, a few states, one reward,
% the coin at either end and the player in the middle. A random presser
% takes a long time; the best player walks straight there. The view (radius
% 4) shows the coin from anywhere in the corridor.
cell(floor). cell(wall). cell(coin). cell(me).
key_dir(right, 0). key_dir(left, 2).
step(me, floor, floor, me) :- swap.
step(me, coin, floor, me) :- swap, gain(coins, 1).
r(A, B, C, D, R, Dir) :- key_dir(K, Dir), step(A, B, C, D), key(K, G), R = 10 * G.
meter(coins, stock(0, 0, 1)).
show(coins, number(1), 'COINS', top_left).
character(walker, me).
spawn(walker, 3, 0).
view(me, 4).
world_size(7, 7).                            % (boards are square: the corridor is row 0, walls elsewhere)
color(floor, '#202830'). color(wall, '#707070'). color(coin, '#f0c020'). color(me, '#40c0f0').
begin :- forall(( between(0, 6, X), between(0, 6, Y), ( Y > 0 ; X =:= 0 ; X =:= 6 ) ), write(X, Y, wall)),
    random_member(C, [1, 5]), write(C, 0, coin).
happen(inf, terminal(won), 60) :- self(T), measure(T, coins, 1), finish('The coin').
drive(walker, me, []).
reward(walker, coins).

policy_value(walker, [ cells(patch(1)), embed(4), conv(8, 3, 2), flatten, join(side), dense(32), heads([keys, value]) ]).
learn(walker, ppo([ envs(8), horizon(32), epochs(4), minibatch(64), rate(3.0e-3), entropy_weight(0.01),
                    discount(0.97), episode_limit(60), steps(30_000), seed(1) ])).
