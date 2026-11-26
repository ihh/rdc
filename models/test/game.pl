% The game layer on a small board (tests/test_game.mjs): a player stepping
% toward held keys, NPC walkers w(npc) that walk at random, a walker w(me) of
% the player's kind that no one plays, and a reaction that pays everyone
% (all_gain/2).
cell(empty). cell(wall). cell(me). cell(w(npc)). cell(w(me)). cell(coin).

r(w(npc), coin, w(npc), empty, 40.0) :- all_gain(score, 10).   % an NPC next to a coin eats it: 10 points each
r(w(npc), empty, empty, w(npc), 2.0).                          % NPCs walk at random

key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
step(me, empty, empty, me) :- gain(steps, 1), swap.
step(me, coin, empty, me) :- gain(steps, 1), swap.
r(A, B, C, D, R, Dir) :- key_dir(K, Dir), step(A, B, C, D), key(K, G), R = 10 * G.

meter(score, stock(0, 0, 1000)).
meter(steps, stock(0, 0, 1000)).
meter(coins, count(coin)).
show(score, number(4), 'SCORE', top_left).

character(player, me).
spawn(player, X, Y) :- rows(Rows), find_in_rows(Rows, '@', X, Y).
happen(inf, world(eaten), 20) :- count_type(coin, 0), finish('All coins eaten').
happen(inf, world(timeout), 0.0166666666666667) :- finish('Out of time').   % once, after 60 s

color(empty, '#000000'). color(wall, '#777777'). color(me, '#55ccff').
color(w(_), '#dd66dd'). color(coin, '#ffcc33').

include('../lib/rows.pl').   % draw_rows/1
world_size(24, 9).
begin :- rows(Rows), draw_rows(Rows).
rows(['########################',
       '#                      #',
       '#   @                  #',
       '#                      #',
       '#        c   c         #',
       '#   n                  #',
       '# p                    #',
       '#                  n   #',
       '########################']).
legend('#', wall). legend(' ', empty). legend('@', empty).
legend(n, w(npc)). legend(p, w(me)). legend(c, coin).
