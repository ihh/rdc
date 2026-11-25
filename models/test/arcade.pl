% Layer features on one board (tests/test_game.mjs): a shot that needs a
% clear line to a target (ray guard; transparent/1) and costs ammunition
% (cost/3, refill/2), sight, and a rate that a held key switches on (input/2,
% input_key/2).
cell(empty). cell(wall). cell(inv). cell(p). cell(me). cell(spark). cell(target).
cell(raft). cell(water).

r(raft, water, water, raft, 5.0 * W) :- input(wind, W).     % drifts only in the wind
input_key(wind, g).

action(zap, D, me, empty, me, spark, stay) :- direction(D).
key(f, zap, 0, ray(10, target)).
key(z, zap, 2, pressed).                      % westward, no target needed
cost(zap, ammo, 1).
meter(ammo, stock(2, 0, 2)).
refill(ammo, 0.5).
transparent(empty). transparent(spark). transparent(water).

cursor(player, first(me)).
sight(player, 6).

level(['####################',
       '#                  #',
       '#  iii             #',
       '#                  #',
       '#  ppp             #',
       '#                  #',
       '#              p   #',
       '#              p   #',
       '#  @    #   t      #',
       '#                  #',
       '#  ~~~~~~r~~~~~    #',
       '####################']).
legend('#', wall). legend(' ', empty). legend(i, inv). legend(p, p). legend('@', me).
legend(t, target). legend('~', water). legend(r, raft).
color(empty, '#000000'). color(wall, '#666666').
