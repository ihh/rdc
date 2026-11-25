% The game layer on a small board (tests/test_game.mjs): a player cursor moved
% by keys, NPC walkers w(npc) whose own rule takes the walking action at
% random, a walker w(me) of the player's kind with no such rule, and a reaction
% that scores (gain/2).
cell(empty). cell(wall). cell(me). cell(w(npc)). cell(w(me)). cell(coin).

r(w(npc), coin, w(npc), empty, 40.0) :- gain(score, 10).   % an NPC next to a coin eats it: 10 points
r(me, npc, me, npc, 0.0).                    % (a rule that never fires)

action(go(D), D, me, empty, empty, me, follow) :- direction(D), gain(steps, 1).
action(go(D), D, me, coin, empty, me, follow) :- direction(D), gain(steps, 1).
action(walk, D, w(W), empty, empty, w(W), follow) :- direction(D), cell(w(W)).
r(A, B, C, D, 2.0) :- A = w(npc), action(walk, _, A, B, C, D, _).   % NPCs walk at random

key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
key(K, go(D), D, all([latest([up, down, left, right]), repeat(180, 90)])) :- key_dir(K, D).

cursor(player, first(me)).

meter(score, stock(0, 0, 1000)).
meter(steps, stock(0, 0, 1000)).
meter(coins, count(coin)).
show(score, number(4), 'SCORE', top_left).

over(win, meter(coins, eq, 0), 'All coins eaten').
over(lose, after(60000), 'Out of time').

color(empty, '#000000'). color(wall, '#777777'). color(me, '#55ccff').
color(w(_), '#dd66dd'). color(coin, '#ffcc33').

level(['########################',
       '#                      #',
       '#   @                  #',
       '#                      #',
       '#        c   c         #',
       '#   n                  #',
       '# p                    #',
       '#                  n   #',
       '########################']).
legend('#', wall). legend(' ', empty). legend('@', me).
legend(n, w(npc)). legend(p, w(me)). legend(c, coin).
