% Layer primitives on one board (tests/test_game.mjs): a formation that
% marches in lockstep (sweep), a row that rotates and carries a cursor
% (shift), a two-cell piece that falls as a unit (stamp), a shot that needs a
% clear line to a target (ray guard; transparent/1), sight, and a rate that a
% held key switches on (input/2, input_key/2).
cell(empty). cell(wall). cell(inv). cell(p). cell(me). cell(spark). cell(target).
cell(raft). cell(water).

r(raft, water, water, raft, 5.0 * W) :- input(wind, W).     % drifts only in the wind
input_key(wind, g).

action(march, 0, inv, empty, empty, inv, stay).
action(march, 0, inv, inv, empty, inv, stay).
sweep(march, 0).
key(m, march, 0, pressed).

shift(drift, 4, 0).
key(k, drift, 0, pressed).

stamp(fall, 1, [c(0, 0, p, empty), c(0, 1, p, p), c(0, 2, empty, p)], to(0, 1)).
key(piece, j, fall, 1, pressed).

action(zap, D, me, empty, me, spark, stay) :- direction(D).
key(f, zap, 0, ray(10, target)).
transparent(empty). transparent(spark). transparent(water).

cursor(player, first(me)).
cursor(piece, at(15, 6)).
cursor(rider, at(3, 4)).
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
