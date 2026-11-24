% The game layer on a small board (tests/test_game.mjs): a player cursor moved
% by keys, NPCs that take the same kind of action at random, a second cursor
% bound to one NPC and moved only by a timer, and a receipt that scores.
cell(empty). cell(wall). cell(me). cell(npc). cell(coin). cell(pop).

r(npc, coin, npc, pop, 40.0).                % an NPC next to a coin eats it
r(me, npc, me, npc, 0.0).                    % (a rule that never fires)

action(go(D), D, me, empty, empty, me, follow) :- direction(D).
action(go(D), D, me, coin, empty, me, follow) :- direction(D).
action(walk, D, npc, empty, empty, npc, follow) :- direction(D).
npc_rate(walk, npc, 2.0).

key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
key(K, go(D), D, all([latest([up, down, left, right]), repeat(180, 90)])) :- key_dir(K, D).
timer(puppet, 250, walk, 0).                 % the bound NPC walks east, four times a second

cursor(player, first(me)).
cursor(puppet, at(2, 6)).

meter(score, stock(0, 0, 1000)).
meter(steps, stock(0, 0, 1000)).
meter(coins, count(coin)).
gain(go(_), steps, 1).
receipt(pop, score, 10, empty).
show(score, number(4), 'SCORE', top_left).

over(win, meter(coins, eq, 0), 'All coins eaten').
over(lose, after(60000), 'Out of time').

color(empty, '#000000'). color(wall, '#777777'). color(me, '#55ccff').
color(npc, '#dd66dd'). color(coin, '#ffcc33'). color(pop, '#ffffff').

level(['########################',
       '#                      #',
       '#   @                  #',
       '#                      #',
       '#        c   c         #',
       '#   n                  #',
       '# n                    #',
       '#                  n   #',
       '########################']).
legend('#', wall). legend(' ', empty). legend('@', me).
legend(n, npc). legend(c, coin).
