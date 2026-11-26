% Layer features on one board (tests/test_game.mjs): a shot that spends
% ammunition (gain/2 in the command, refilled by happen/3), sight through transparent/1
% cells, and a rate that a held key switches on (input/2, input_key/2).
cell(empty). cell(wall). cell(inv). cell(p). cell(me). cell(spark). cell(target).
cell(raft). cell(water).

r(raft, water, water, raft, 5.0 * W) :- input(wind, W).     % drifts only in the wind
input_key(wind, g).

command(zap, D, me, empty, me, spark) :- direction(D), gain(ammo, -1).
key(f, pressed, keypress(player, zap, 0)).
key(z, pressed, keypress(player, zap, 2)).                      % westward, no target needed
meter(ammo, stock(2, 0, 2)).
happen(inf, ammo, 0.5) :- gain(ammo, 1).
transparent(empty). transparent(spark). transparent(water).

sight(player, 6).

include('../lib/game.pl').   % keypress/3
include('../lib/rows.pl').   % draw_rows/1
world_size(20, 12).
begin :- rows(Rows), draw_rows(Rows).
begin :- once(read(X, Y, me)), place(player, X, Y).
rows(['####################',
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
