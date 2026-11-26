% Layer features on one board (tests/test_game.mjs): a shot that spends
% ammunition carried in the shooter's state (refilled by a slow reaction),
% sight through transparent/1 cells, and a tap that fires once.
cell(empty). cell(wall). cell(inv). cell(p). cell(spark). cell(target).
cell(me(A)) :- between(0, 2, A).                 % the shooter, with A shots

r(me(A), empty, me(A1), spark, R, 0) :- A > 0, A1 is A - 1, key(f, G), R = 20 * G.   % eastward
r(me(A), empty, me(A1), spark, R, 2) :- A > 0, A1 is A - 1, key(z, G), R = 20 * G.   % westward
r(me(A), X, me(A1), X, 0.125) :- cell(X), A < 2, A1 is A + 1.    % a shot back every two seconds
transparent(empty). transparent(spark).

character(shooter, me(2)).
spawn(shooter, X, Y) :- rows(Rows), find_in_rows(Rows, '@', X, Y).
sight(me(_), 6).

include('../lib/rows.pl').   % draw_rows/1
world_size(20, 12).
begin :- rows(Rows), draw_rows(Rows).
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
       '#                  #',
       '####################']).
legend('#', wall). legend(' ', empty). legend(i, inv). legend(p, p). legend('@', empty).
legend(t, target).
color(empty, '#000000'). color(wall, '#666666').
